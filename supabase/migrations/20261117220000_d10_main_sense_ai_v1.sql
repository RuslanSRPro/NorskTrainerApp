-- 20261117220000_d10_main_sense_ai_v1.sql
-- C-1117-21 (agreed 17.11.2026, package "main sense of the card", part 4): the AI checks which Lexin entry of a word is
-- its MOST COMMON sense. Lexin's own first entry is not always the common one (sette: "настроювати" before
-- "ставити"; vare: "догляд" before "товар"), and no sign in the definitions separates these cases (query 605).
--   * when: a word card whose pinned main sense comes from Lexin's order (reason lexin_order / lexin_order_repinned)
--     and has two or more Lexin entries with a Ukrainian translation -> queued once (trigger on the pin table). A pin
--     with reason 'confirmed' or 'ai_frequency' is not queued again; a re-pin (the entry left Lexin's answer) is.
--   * the AI gets the entries (id, Norwegian definition, Ukrainian / English translations) and answers with ONE entry
--     id; the code checks it is one of the card's current entries. Agrees -> reason 'ai_frequency' (checked, nothing
--     changes); another entry with high / medium confidence -> the pin moves there (old pin into history);
--     low confidence -> nothing changes (status review).
--   * the AI chooses an ENTRY, never a translation text; the translations stay those of Lexin and of chains 8 / 9.
--     The word's frequency and Kelly are not touched.
--   * worker: main-sense-ai-worker; woken after each job (pipeline-supervisor) and every 5 minutes (pg_cron).
--   * once: the pins made since 20261117200000 (today's analyses) are queued; older cards are not touched.
BEGIN;

CREATE TABLE IF NOT EXISTS private.d10_main_sense_ai_config_v1 (
  singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
  enabled boolean NOT NULL DEFAULT true,
  model text NOT NULL DEFAULT 'gemini-2.5-flash',
  model_thinking text DEFAULT '0',
  fallback_model text NOT NULL DEFAULT 'gpt-6-luna',
  fallback_thinking text DEFAULT 'low',
  batch_size integer NOT NULL DEFAULT 20 CHECK (batch_size BETWEEN 1 AND 40),
  batches_per_call integer NOT NULL DEFAULT 6 CHECK (batches_per_call BETWEEN 1 AND 20),
  daily_item_limit integer NOT NULL DEFAULT 2000 CHECK (daily_item_limit >= 0)
);
INSERT INTO private.d10_main_sense_ai_config_v1 (singleton) VALUES (true) ON CONFLICT DO NOTHING;

CREATE TABLE IF NOT EXISTS private.d10_main_sense_ai_queue_v1 (
  lexeme_id uuid PRIMARY KEY REFERENCES public.lexemes(id) ON DELETE CASCADE,
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'leased', 'done', 'review', 'failed')),
  pinned_ref text,                 -- the pin the AI was asked about (a newer pin makes the answer stale)
  attempts integer NOT NULL DEFAULT 0,
  lease_until timestamptz,
  requested_at timestamptz NOT NULL DEFAULT now(),
  finished_at timestamptz,
  ai_answer text, ai_confidence text, ai_model text, outcome text, last_error text
);
REVOKE ALL ON private.d10_main_sense_ai_config_v1 FROM PUBLIC;
REVOKE ALL ON private.d10_main_sense_ai_queue_v1 FROM PUBLIC;

-- the Lexin entries of a word card with a Ukrainian translation, as the card shows them (another decided homograph
-- is left out, like in get_canonical_lexeme_translations_v1)
CREATE OR REPLACE FUNCTION private.d10_main_sense_entries_v1(p_lexeme_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public, private AS $$
  WITH pin AS (
    SELECT m.homograph FROM private.d10_card_main_sense_v1 m WHERE m.lexeme_id = p_lexeme_id AND m.source = 'lexin'
  ), rows AS (
    SELECT t.source_entry_id::text AS entry_id, t.entry_order, t.sense_rank, t.translation_rank, t.id,
      t.language_code, t.source_homograph,
      coalesce(nullif(btrim(t.canonical_translation), ''), t.translation) AS tr
    FROM public.entity_translations t
    WHERE t.lexeme_id = p_lexeme_id AND t.expression_id IS NULL AND t.source = 'lexin'
      AND t.translation_type = 'primary' AND t.language_code IN ('uk', 'en') AND t.source_entry_id IS NOT NULL
      AND nullif(btrim(t.translation), '') IS NOT NULL
      AND NOT (t.source_homograph IS NOT NULL AND (SELECT homograph FROM pin) IS NOT NULL
               AND t.source_homograph <> (SELECT homograph FROM pin))
  ), entries AS (
    SELECT r.entry_id, min(r.entry_order) AS entry_order,
      (array_agg(r.tr ORDER BY r.sense_rank NULLS LAST, r.translation_rank NULLS LAST, r.id)
         FILTER (WHERE r.language_code = 'uk'))[1:3] AS uk,
      (array_agg(r.tr ORDER BY r.sense_rank NULLS LAST, r.translation_rank NULLS LAST, r.id)
         FILTER (WHERE r.language_code = 'en'))[1:2] AS en
    FROM rows r GROUP BY r.entry_id
  )
  SELECT coalesce(jsonb_agg(jsonb_build_object('id', e.entry_id, 'uk', to_jsonb(e.uk), 'en', coalesce(to_jsonb(e.en), '[]'::jsonb),
      'definition', (SELECT left(string_agg(d.definition, ' / ' ORDER BY d.definition), 300) FROM public.entity_definitions d
                     WHERE d.lexeme_id = p_lexeme_id AND d.expression_id IS NULL AND d.source = 'lexin'
                       AND d.language_code = 'nb' AND d.source_entry_id::text = e.entry_id))
    ORDER BY e.entry_order NULLS LAST, e.entry_id), '[]'::jsonb)
  FROM entries e WHERE e.uk IS NOT NULL AND cardinality(e.uk) > 0
$$;

-- queue a word card when its Lexin pin comes from Lexin's order and it has 2+ entries (trigger on the pin table)
CREATE OR REPLACE FUNCTION private.d10_main_sense_ai_enqueue_v1(p_lexeme_id uuid, p_main_ref text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, private AS $$
BEGIN
  IF p_lexeme_id IS NULL OR jsonb_array_length(private.d10_main_sense_entries_v1(p_lexeme_id)) < 2 THEN RETURN false; END IF;
  INSERT INTO private.d10_main_sense_ai_queue_v1 (lexeme_id, pinned_ref) VALUES (p_lexeme_id, p_main_ref)
  ON CONFLICT (lexeme_id) DO UPDATE SET status = 'pending', pinned_ref = EXCLUDED.pinned_ref, attempts = 0,
    lease_until = NULL, requested_at = now(), finished_at = NULL, last_error = NULL
  WHERE private.d10_main_sense_ai_queue_v1.pinned_ref IS DISTINCT FROM EXCLUDED.pinned_ref
     OR private.d10_main_sense_ai_queue_v1.status = 'failed';
  RETURN true;
END $$;

CREATE OR REPLACE FUNCTION private.d10_main_sense_ai_pin_trigger_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, private AS $$
BEGIN
  IF NEW.lexeme_id IS NOT NULL AND NEW.source = 'lexin' AND NEW.reason IN ('lexin_order', 'lexin_order_repinned')
     AND (TG_OP = 'INSERT' OR OLD.main_ref IS DISTINCT FROM NEW.main_ref) THEN
    PERFORM private.d10_main_sense_ai_enqueue_v1(NEW.lexeme_id, NEW.main_ref);
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS d10_main_sense_ai_pin_v1 ON private.d10_card_main_sense_v1;
CREATE TRIGGER d10_main_sense_ai_pin_v1 AFTER INSERT OR UPDATE OF main_ref ON private.d10_card_main_sense_v1
  FOR EACH ROW EXECUTE FUNCTION private.d10_main_sense_ai_pin_trigger_v1();

CREATE OR REPLACE FUNCTION public.d10_main_sense_ai_pending_v1()
RETURNS integer LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, private AS $$
  SELECT CASE WHEN (SELECT enabled FROM private.d10_main_sense_ai_config_v1) THEN
    (SELECT count(*)::integer FROM private.d10_main_sense_ai_queue_v1
     WHERE (status = 'pending' OR (status = 'leased' AND lease_until < now())) AND attempts < 3) ELSE 0 END
$$;

-- a batch for the worker (the job's words first), with the entries of each card and the config
CREATE OR REPLACE FUNCTION public.d10_main_sense_ai_lease_v1(p_limit integer, p_job_id uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, private AS $$
DECLARE
  v_cfg private.d10_main_sense_ai_config_v1;
  v_left integer;
  v_items jsonb;
BEGIN
  SELECT * INTO v_cfg FROM private.d10_main_sense_ai_config_v1;
  v_left := greatest(v_cfg.daily_item_limit - (SELECT count(*) FROM private.d10_main_sense_ai_queue_v1
             WHERE finished_at > now() - interval '24 hours' AND status IN ('done', 'review')), 0);
  IF NOT v_cfg.enabled OR v_left = 0 THEN
    RETURN jsonb_build_object('ok', true, 'items', '[]'::jsonb, 'enabled', v_cfg.enabled, 'daily_left', v_left);
  END IF;
  WITH pick AS (
    SELECT q.lexeme_id FROM private.d10_main_sense_ai_queue_v1 q
    WHERE (q.status = 'pending' OR (q.status = 'leased' AND q.lease_until < now())) AND q.attempts < 3
    ORDER BY (p_job_id IS NOT NULL AND EXISTS (SELECT 1 FROM public.lexeme_processing_items i
               WHERE i.job_id = p_job_id AND i.lexeme_id = q.lexeme_id)) DESC, q.requested_at
    LIMIT least(greatest(coalesce(p_limit, 20), 1), 40, v_left)
    FOR UPDATE SKIP LOCKED
  ), upd AS (
    UPDATE private.d10_main_sense_ai_queue_v1 q SET status = 'leased', lease_until = now() + interval '5 minutes',
      attempts = q.attempts + 1
    FROM pick WHERE q.lexeme_id = pick.lexeme_id
    RETURNING q.lexeme_id
  )
  SELECT coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'lemma', l.lemma, 'pos', l.pos,
      'entries', private.d10_main_sense_entries_v1(l.id))), '[]'::jsonb)
  INTO v_items FROM upd JOIN public.lexemes l ON l.id = upd.lexeme_id;
  RETURN jsonb_build_object('ok', true, 'items', v_items, 'enabled', true, 'daily_left', v_left,
    'model', v_cfg.model, 'model_thinking', v_cfg.model_thinking, 'fallback_model', v_cfg.fallback_model,
    'fallback_thinking', v_cfg.fallback_thinking, 'batch_size', v_cfg.batch_size, 'batches_per_call', v_cfg.batches_per_call);
END $$;

-- the answers: [{id, entry_id, confidence} | {id, error}]
CREATE OR REPLACE FUNCTION public.d10_main_sense_ai_record_v1(p_results jsonb, p_model text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, private AS $$
DECLARE
  r record;
  q private.d10_main_sense_ai_queue_v1;
  m private.d10_card_main_sense_v1;
  v_outcome text;
  v_n jsonb := '{}'::jsonb;
BEGIN
  FOR r IN SELECT * FROM jsonb_to_recordset(coalesce(p_results, '[]'::jsonb)) AS x(id uuid, entry_id text, confidence text, error text)
  LOOP
    -- only a leased item takes an answer (a late answer after the lease ran out is ignored)
    SELECT * INTO q FROM private.d10_main_sense_ai_queue_v1 WHERE lexeme_id = r.id AND status = 'leased' FOR UPDATE;
    CONTINUE WHEN NOT FOUND;
    SELECT * INTO m FROM private.d10_card_main_sense_v1 WHERE lexeme_id = r.id AND source = 'lexin' FOR UPDATE;
    IF r.error IS NOT NULL OR nullif(btrim(r.entry_id), '') IS NULL THEN
      UPDATE private.d10_main_sense_ai_queue_v1 SET status = CASE WHEN attempts >= 3 THEN 'failed' ELSE 'pending' END,
        lease_until = NULL, last_error = left(coalesce(r.error, 'no_answer'), 300) WHERE lexeme_id = r.id;
      v_outcome := 'retry';
    ELSIF m.id IS NULL OR m.reason = 'confirmed' OR m.main_ref IS DISTINCT FROM q.pinned_ref THEN
      v_outcome := 'stale';          -- no pin, confirmed by hand, or re-pinned since the lease: nothing changes
    ELSIF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(private.d10_main_sense_entries_v1(r.id)) e
                      WHERE e->>'id' = btrim(r.entry_id)) THEN
      v_outcome := 'review_unknown_entry';
    ELSIF btrim(r.entry_id) = m.main_ref THEN
      UPDATE private.d10_card_main_sense_v1 SET reason = 'ai_frequency', decided_at = now() WHERE id = m.id;
      v_outcome := 'agreed';
    ELSIF r.confidence IN ('high', 'medium') THEN
      UPDATE private.d10_card_main_sense_v1 SET
        history = history || jsonb_build_array(jsonb_build_object('main_ref', main_ref, 'reason', reason,
          'decided_at', decided_at, 'replaced_by', p_model)),
        main_ref = btrim(r.entry_id), reason = 'ai_frequency', decided_at = now()
      WHERE id = m.id;
      v_outcome := 'changed';
    ELSE
      v_outcome := 'review_low_confidence';
    END IF;
    IF v_outcome <> 'retry' THEN
      UPDATE private.d10_main_sense_ai_queue_v1 SET
        status = CASE WHEN v_outcome LIKE 'review%' THEN 'review' ELSE 'done' END,
        ai_answer = btrim(r.entry_id), ai_confidence = r.confidence, ai_model = p_model, outcome = v_outcome,
        lease_until = NULL, finished_at = now(), last_error = NULL
      WHERE lexeme_id = r.id;
    END IF;
    v_n := jsonb_set(v_n, ARRAY[v_outcome], to_jsonb(coalesce((v_n->>v_outcome)::integer, 0) + 1));
  END LOOP;
  RETURN jsonb_build_object('ok', true, 'outcomes', v_n);
END $$;

CREATE OR REPLACE FUNCTION public.d10_main_sense_ai_tick_v1()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, private AS $$
DECLARE v_pending integer := public.d10_main_sense_ai_pending_v1();
BEGIN
  IF v_pending = 0 THEN RETURN jsonb_build_object('ok', true, 'pending', 0); END IF;
  RETURN jsonb_build_object('ok', true, 'pending', v_pending,
    'called', public.d10_synonym_bm_call_edge_v1('main-sense-ai-worker', jsonb_build_object('reason', 'cron')));
END $$;

REVOKE ALL ON FUNCTION private.d10_main_sense_entries_v1(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.d10_main_sense_ai_enqueue_v1(uuid, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.d10_main_sense_ai_pin_trigger_v1() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.d10_main_sense_ai_pending_v1() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.d10_main_sense_ai_lease_v1(integer, uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.d10_main_sense_ai_record_v1(jsonb, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.d10_main_sense_ai_tick_v1() FROM PUBLIC;
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    EXECUTE 'REVOKE ALL ON FUNCTION public.d10_main_sense_ai_pending_v1() FROM anon, authenticated';
    EXECUTE 'REVOKE ALL ON FUNCTION public.d10_main_sense_ai_lease_v1(integer, uuid) FROM anon, authenticated';
    EXECUTE 'REVOKE ALL ON FUNCTION public.d10_main_sense_ai_record_v1(jsonb, text) FROM anon, authenticated';
    EXECUTE 'REVOKE ALL ON FUNCTION public.d10_main_sense_ai_tick_v1() FROM anon, authenticated';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.d10_main_sense_ai_pending_v1() TO service_role';
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.d10_main_sense_ai_lease_v1(integer, uuid) TO service_role';
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.d10_main_sense_ai_record_v1(jsonb, text) TO service_role';
  END IF;
END $$;

-- once: the pins made since 20261117200000 (today's analyses); older cards are not touched
DO $once$
BEGIN
  PERFORM private.d10_main_sense_ai_enqueue_v1(m.lexeme_id, m.main_ref)
  FROM private.d10_card_main_sense_v1 m
  WHERE m.lexeme_id IS NOT NULL AND m.source = 'lexin' AND m.reason IN ('lexin_order', 'lexin_order_repinned');
  IF to_regprocedure('cron.schedule(text,text,text)') IS NOT NULL THEN
    PERFORM cron.schedule('d10-main-sense-ai-tick', '*/5 * * * *', 'select public.d10_main_sense_ai_tick_v1();');
  END IF;
END $once$;

COMMIT;

SELECT 'd10_main_sense_ai_v1 installed' AS result,
  (SELECT count(*) FROM private.d10_main_sense_ai_queue_v1) AS queued,
  (SELECT count(*) FROM private.d10_card_main_sense_v1 WHERE lexeme_id IS NOT NULL AND source = 'lexin') AS word_pins;
