-- 20261207120000_d10_c1207_01_naob_article_identity_v1.sql  (C-1207-01, decided 07.12.2026)
-- NAOB renumbers homograph articles (fare_2: verb on 22.11, noun on 07.12; være_2, dør_2, lys_3, si_2 alike - queries
-- 1011 / 1013). An address with a homograph number is not a lasting identifier of an article.
--   1. naob_expression_glosses: reference_slug / reference_anchor_id (the link of a «se X» reference: the text has no
--      homograph number, the link has it) and stale_reason (why a row was marked stale).
--   2. private.naob_article_identity_v1: the identity of every published snapshot (headword, part of speech, forms,
--      own definitions, anchors).
--   3. d10_publish_naob_glosses_v2 = v1 + the two link columns + the identity: when the previous recorded snapshot of the
--      same address is a PROVEN other article (headword or part of speech differ, both known), its rows still current
--      are marked superseded (stale_at, stale_reason) - kept for history, never moved to another address, never deleted.
--      A previous snapshot without a recorded identity (all before this migration) proves nothing: its rows stay.
--      v1 is left as it is (no caller after the deploy).
--   4. R9: d10_naob_homograph_decisions_v1 (the decisions of a main card) and d10_rebind_naob_homographs_v1 (moves of
--      decisions to the addresses where their articles are now, all in one call under the card's lock, swaps included;
--      card ids unchanged; history event 'rebind'; the R8 hide links follow the address).
--   5. private.d10_naob_identity_recheck_v1 + record / close: "article identity needs a recheck" per card - listed by
--      get_job_problem_items_v1 (reason naob_article_identity_recheck). It disables nothing.
-- Previous text of get_job_problem_items_v1: migration 20261206230000 (C-1206-07), archived below before the
-- replacement. Safe to run again. Old data are not rewritten.
SET lock_timeout = '5s'; SET statement_timeout = '120s';

CREATE TABLE IF NOT EXISTS private.d10_function_archive_v1 (
  key text PRIMARY KEY,
  function_name text NOT NULL,
  definition text NOT NULL,
  archived_at timestamptz NOT NULL DEFAULT now()
);
REVOKE ALL ON private.d10_function_archive_v1 FROM PUBLIC, anon, authenticated;
INSERT INTO private.d10_function_archive_v1(key, function_name, definition)
SELECT 'c1207-01:' || p.sig, p.sig, pg_get_functiondef(p.sig::regprocedure)
FROM (VALUES ('public.get_job_problem_items_v1(uuid)'),
             ('public.d10_publish_naob_glosses_v1(text,timestamp with time zone,text,integer,jsonb,boolean,boolean)')) AS p(sig)
ON CONFLICT (key) DO NOTHING;

-- ===== 1. columns =====
ALTER TABLE public.naob_expression_glosses ADD COLUMN IF NOT EXISTS reference_slug text;
ALTER TABLE public.naob_expression_glosses ADD COLUMN IF NOT EXISTS reference_anchor_id text;
ALTER TABLE public.naob_expression_glosses ADD COLUMN IF NOT EXISTS stale_reason text;

-- ===== 2. identity of a published snapshot =====
CREATE TABLE IF NOT EXISTS private.naob_article_identity_v1 (
  slug text NOT NULL,
  source_html_sha256 text NOT NULL,
  source_fetched_at timestamptz NOT NULL,
  identity jsonb NOT NULL,
  recorded_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (slug, source_html_sha256)
);
CREATE INDEX IF NOT EXISTS naob_article_identity_v1_slug_time_idx
  ON private.naob_article_identity_v1 (slug, source_fetched_at DESC);
ALTER TABLE private.naob_article_identity_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.naob_article_identity_v1 FROM PUBLIC, anon, authenticated;

-- ===== 3. publication v2 =====
CREATE OR REPLACE FUNCTION public.d10_publish_naob_glosses_v2(
 p_slug text, p_fetched_at timestamptz, p_sha256 text, p_version integer,
 p_rows jsonb, p_prune boolean DEFAULT false, p_empty_verified boolean DEFAULT false,
 p_identity jsonb DEFAULT NULL
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, private AS $fn$
DECLARE page public.naob_article_cache%ROWTYPE; n integer; pruned jsonb; prev record;
  v_conflict text; v_superseded integer := 0; v_prev_sha text;
BEGIN
 SELECT * INTO page FROM public.naob_article_cache WHERE normalized_key=p_slug FOR UPDATE;
 IF NOT FOUND OR page.fetched_at IS DISTINCT FROM p_fetched_at
   OR encode(sha256(convert_to(page.html,'UTF8')),'hex') IS DISTINCT FROM p_sha256 THEN
   RAISE EXCEPTION 'NAOB_SNAPSHOT_CHANGED';
 END IF;
 IF jsonb_typeof(p_rows) IS DISTINCT FROM 'array' OR EXISTS (
   SELECT 1 FROM jsonb_array_elements(p_rows) r
   WHERE r->>'naob_slug' IS DISTINCT FROM p_slug
     OR (r->>'source_fetched_at')::timestamptz IS DISTINCT FROM p_fetched_at
     OR r->>'source_html_sha256' IS DISTINCT FROM p_sha256
     OR (r->>'extractor_version')::integer IS DISTINCT FROM p_version
 ) THEN RAISE EXCEPTION 'NAOB_PUBLICATION_IDENTITY_MISMATCH'; END IF;
 IF p_identity IS NOT NULL AND jsonb_typeof(p_identity) IS DISTINCT FROM 'object' THEN
   RAISE EXCEPTION 'NAOB_ARTICLE_IDENTITY_INVALID';
 END IF;

 -- C-1207-01: the previous recorded snapshot of this address - a proven other article -> its current rows superseded
 IF p_identity IS NOT NULL THEN
   SELECT i.* INTO prev FROM private.naob_article_identity_v1 i
   WHERE i.slug = p_slug AND i.source_html_sha256 IS DISTINCT FROM p_sha256
   ORDER BY i.source_fetched_at DESC LIMIT 1;
   IF FOUND THEN
     v_prev_sha := prev.source_html_sha256;
     IF nullif(prev.identity->>'headword','') IS NOT NULL AND nullif(p_identity->>'headword','') IS NOT NULL
        AND prev.identity->>'headword' IS DISTINCT FROM p_identity->>'headword' THEN
       v_conflict := 'headword_differs';
     ELSIF jsonb_typeof(prev.identity->'pos_bases') = 'array' AND jsonb_typeof(p_identity->'pos_bases') = 'array'
        AND jsonb_array_length(prev.identity->'pos_bases') > 0 AND jsonb_array_length(p_identity->'pos_bases') > 0
        AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements_text(prev.identity->'pos_bases') a(v)
                        JOIN jsonb_array_elements_text(p_identity->'pos_bases') b(v) ON a.v = b.v) THEN
       v_conflict := 'part_of_speech_differs';
     END IF;
   END IF;
 END IF;

 INSERT INTO public.naob_expression_glosses
 (normalized_key,naob_slug,anchor_id,anchor_id_source,expression_lemma,gloss_text,gloss_type,
 context_label,gloss_index,extractor_version,source_fetched_at,source_html_sha256,extracted_at,
 reference_slug,reference_anchor_id)
 SELECT normalized_key,naob_slug,anchor_id,anchor_id_source,expression_lemma,gloss_text,gloss_type,
 context_label,gloss_index,extractor_version,source_fetched_at,source_html_sha256,extracted_at,
 reference_slug,reference_anchor_id
 FROM jsonb_populate_recordset(NULL::public.naob_expression_glosses,p_rows)
 ON CONFLICT (normalized_key,naob_slug,anchor_id,gloss_index) DO UPDATE SET
 expression_lemma=excluded.expression_lemma,gloss_text=excluded.gloss_text,
 gloss_type=excluded.gloss_type,context_label=excluded.context_label,
 anchor_id_source=excluded.anchor_id_source,extractor_version=excluded.extractor_version,
 source_fetched_at=excluded.source_fetched_at,source_html_sha256=excluded.source_html_sha256,
 extracted_at=excluded.extracted_at,
 reference_slug=excluded.reference_slug,reference_anchor_id=excluded.reference_anchor_id;
 GET DIAGNOSTICS n=ROW_COUNT;

 IF v_conflict IS NOT NULL THEN
   UPDATE public.naob_expression_glosses g
   SET stale_at = now(), stale_reason = 'naob_article_identity_incompatible:' || v_conflict
   WHERE g.naob_slug = p_slug AND g.stale_at IS NULL
     AND g.source_html_sha256 IS DISTINCT FROM p_sha256;
   GET DIAGNOSTICS v_superseded = ROW_COUNT;
 END IF;

 IF p_prune AND (n>0 OR p_empty_verified) THEN
   IF n=0 THEN
     pruned:=public.d10_naob_glosses_prune_v2(p_slug,'[]'::jsonb,true);
   ELSE
     pruned:=public.d10_naob_glosses_prune_v1(p_slug,p_rows);
   END IF;
 END IF;

 IF p_identity IS NOT NULL THEN
   INSERT INTO private.naob_article_identity_v1(slug, source_html_sha256, source_fetched_at, identity)
   VALUES (p_slug, p_sha256, p_fetched_at, p_identity)
   ON CONFLICT (slug, source_html_sha256) DO UPDATE
     SET source_fetched_at = excluded.source_fetched_at, identity = excluded.identity, recorded_at = now();
 END IF;

 INSERT INTO private.naob_gloss_publications_v1
 (slug,source_fetched_at,source_html_sha256,extractor_version,row_count)
 VALUES(p_slug,p_fetched_at,p_sha256,p_version,n)
 ON CONFLICT(slug) DO UPDATE SET source_fetched_at=excluded.source_fetched_at,
 source_html_sha256=excluded.source_html_sha256,extractor_version=excluded.extractor_version,
 row_count=excluded.row_count,completed_at=now();
 RETURN jsonb_build_object('upserted',n,'pruned',pruned,
   'superseded', CASE WHEN v_conflict IS NULL THEN NULL
                      ELSE jsonb_build_object('reason', v_conflict, 'rows', v_superseded,
                                              'previous_sha256', v_prev_sha) END);
END $fn$;
REVOKE ALL ON FUNCTION public.d10_publish_naob_glosses_v2(text,timestamptz,text,integer,jsonb,boolean,boolean,jsonb)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_publish_naob_glosses_v2(text,timestamptz,text,integer,jsonb,boolean,boolean,jsonb)
  TO service_role;

-- ===== 4. R9: decisions of a main card, moves by identity =====
CREATE OR REPLACE FUNCTION public.d10_naob_homograph_decisions_v1(p_main_lexeme_id uuid)
RETURNS TABLE(slug text, decision text, hgno integer, card_lexeme_id uuid, definition text, evidence jsonb)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'private' AS $fn$
  SELECT c.slug, c.decision, c.hgno, c.card_lexeme_id, c.definition, c.evidence
  FROM private.d10_naob_homograph_cards_v1 c
  WHERE c.main_lexeme_id = p_main_lexeme_id
  ORDER BY c.slug;
$fn$;
REVOKE ALL ON FUNCTION public.d10_naob_homograph_decisions_v1(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_naob_homograph_decisions_v1(uuid) TO service_role;

-- p_moves: [{old_slug, new_slug, hgno, definition, evidence}]. All or nothing, under the same lock as
-- d10_record_naob_homograph_v1. Every old address must carry a decision; every new address must be free after the
-- moves (free now, or the old address of another move: a swap). Run twice (a concurrent division): the second call
-- finds every move done and answers already_rebound.
CREATE OR REPLACE FUNCTION public.d10_rebind_naob_homographs_v1(p_main_lexeme_id uuid, p_moves jsonb, p_job_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
DECLARE m record; v_old private.d10_naob_homograph_cards_v1%ROWTYPE; v_done integer := 0; v_total integer;
BEGIN
  IF jsonb_typeof(p_moves) IS DISTINCT FROM 'array' OR jsonb_array_length(p_moves) = 0 THEN
    RAISE EXCEPTION 'NAOB_REBIND_MOVES_REQUIRED';
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_moves) e
             WHERE coalesce(e->>'old_slug','') !~ '^[A-Za-z0-9%._-]+$'
                OR coalesce(e->>'new_slug','') !~ '^[A-Za-z0-9%._-]+$'
                OR e->>'old_slug' = e->>'new_slug') THEN
    RAISE EXCEPTION 'NAOB_HOMOGRAPH_SLUG_INVALID';
  END IF;
  IF (SELECT count(DISTINCT e->>'old_slug') <> count(*) OR count(DISTINCT e->>'new_slug') <> count(*)
      FROM jsonb_array_elements(p_moves) e) THEN
    RAISE EXCEPTION 'NAOB_REBIND_MOVES_DUPLICATE';
  END IF;
  v_total := jsonb_array_length(p_moves);

  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('d10_naob_homograph:' || p_main_lexeme_id::text, 0));

  -- already done by a concurrent call: every new address carries the decision rebound from its old address
  SELECT count(*) INTO v_done
  FROM jsonb_array_elements(p_moves) e
  JOIN private.d10_naob_homograph_cards_v1 c
    ON c.main_lexeme_id = p_main_lexeme_id AND c.slug = e->>'new_slug'
   AND c.evidence->'rebound_from'->>'slug' = e->>'old_slug'
  WHERE NOT EXISTS (SELECT 1 FROM private.d10_naob_homograph_cards_v1 o
                    WHERE o.main_lexeme_id = p_main_lexeme_id AND o.slug = e->>'old_slug'
                      AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(p_moves) e2 WHERE e2->>'new_slug' = o.slug));
  IF v_done = v_total THEN RETURN jsonb_build_object('status', 'already_rebound', 'moves', v_total); END IF;

  IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_moves) e
             WHERE NOT EXISTS (SELECT 1 FROM private.d10_naob_homograph_cards_v1 c
                               WHERE c.main_lexeme_id = p_main_lexeme_id AND c.slug = e->>'old_slug')) THEN
    RETURN jsonb_build_object('status', 'old_missing');
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_moves) e
             JOIN private.d10_naob_homograph_cards_v1 c
               ON c.main_lexeme_id = p_main_lexeme_id AND c.slug = e->>'new_slug'
             WHERE NOT EXISTS (SELECT 1 FROM jsonb_array_elements(p_moves) e2 WHERE e2->>'old_slug' = c.slug)) THEN
    RETURN jsonb_build_object('status', 'target_taken');
  END IF;

  -- history first, then via a temporary address (the primary key is main + slug), then to the new address
  FOR m IN SELECT e->>'old_slug' AS old_slug, e->>'new_slug' AS new_slug, (e->>'hgno')::integer AS hgno,
                  nullif(e->>'definition','') AS definition, coalesce(e->'evidence','{}'::jsonb) AS evidence, o AS ord
           FROM jsonb_array_elements(p_moves) WITH ORDINALITY x(e, o) LOOP
    SELECT * INTO v_old FROM private.d10_naob_homograph_cards_v1
    WHERE main_lexeme_id = p_main_lexeme_id AND slug = m.old_slug;
    INSERT INTO private.d10_naob_homograph_history_v2(main_lexeme_id, slug, event, previous, incoming)
    VALUES (p_main_lexeme_id, m.old_slug, 'rebind', to_jsonb(v_old),
            jsonb_build_object('slug', m.new_slug, 'hgno', m.hgno, 'definition', m.definition,
                               'evidence', m.evidence, 'job_id', p_job_id));
    UPDATE private.d10_naob_homograph_cards_v1
    SET slug = 'c1207-rebind-' || m.ord
    WHERE main_lexeme_id = p_main_lexeme_id AND slug = m.old_slug;
  END LOOP;
  FOR m IN SELECT e->>'old_slug' AS old_slug, e->>'new_slug' AS new_slug, (e->>'hgno')::integer AS hgno,
                  nullif(e->>'definition','') AS definition, coalesce(e->'evidence','{}'::jsonb) AS evidence, o AS ord
           FROM jsonb_array_elements(p_moves) WITH ORDINALITY x(e, o) LOOP
    UPDATE private.d10_naob_homograph_cards_v1 c
    SET slug = m.new_slug,
        hgno = coalesce(m.hgno, c.hgno),
        definition = coalesce(m.definition, c.definition),
        evidence = c.evidence || jsonb_build_object(
          'rebound_from', jsonb_build_object('slug', m.old_slug, 'hgno', c.hgno, 'definition', c.definition,
                                             'at', now(), 'job_id', p_job_id),
          'identity', m.evidence->'identity')
    WHERE c.main_lexeme_id = p_main_lexeme_id AND c.slug = 'c1207-rebind-' || m.ord;
    -- an R8 hide link names the article by its address: it follows the article
    UPDATE private.d10_lexeme_merge_links_v1 k
    SET evidence = k.evidence || jsonb_build_object('slug', m.new_slug, 'rebound_from_slug', m.old_slug)
    WHERE k.visible_lexeme_id = p_main_lexeme_id AND k.reason = 'naob_r8_same_forms_as_main'
      AND k.evidence->>'slug' = m.old_slug
      AND NOT (k.evidence ? 'rebound_from_slug' AND k.evidence->>'rebound_from_slug' = m.old_slug);
  END LOOP;
  RETURN jsonb_build_object('status', 'rebound', 'moves', v_total);
END $fn$;
REVOKE ALL ON FUNCTION public.d10_rebind_naob_homographs_v1(uuid, jsonb, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_rebind_naob_homographs_v1(uuid, jsonb, uuid) TO service_role;

-- ===== 5. "article identity needs a recheck" =====
CREATE TABLE IF NOT EXISTS private.d10_naob_identity_recheck_v1 (
  lexeme_id uuid NOT NULL REFERENCES public.lexemes(id) ON DELETE CASCADE,
  kind text NOT NULL CHECK (kind IN ('r9_decision', 'bound_forms')),
  slug text NOT NULL,
  verdict text NOT NULL CHECK (verdict IN ('identity_incompatible', 'identity_undetermined')),
  detail jsonb NOT NULL DEFAULT '{}'::jsonb,
  job_id uuid,
  opened_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  closed_at timestamptz,
  close_detail jsonb,
  PRIMARY KEY (lexeme_id, kind, slug)
);
CREATE INDEX IF NOT EXISTS d10_naob_identity_recheck_v1_open_idx
  ON private.d10_naob_identity_recheck_v1 (lexeme_id) WHERE closed_at IS NULL;
ALTER TABLE private.d10_naob_identity_recheck_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.d10_naob_identity_recheck_v1 FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.d10_record_naob_identity_recheck_v1(p_lexeme_id uuid, p_kind text, p_slug text,
  p_verdict text, p_detail jsonb, p_job_id uuid)
RETURNS void LANGUAGE sql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'private' AS $fn$
  INSERT INTO private.d10_naob_identity_recheck_v1 AS r (lexeme_id, kind, slug, verdict, detail, job_id)
  VALUES (p_lexeme_id, p_kind, p_slug, p_verdict, coalesce(p_detail, '{}'::jsonb), p_job_id)
  ON CONFLICT (lexeme_id, kind, slug) DO UPDATE
    SET verdict = excluded.verdict, detail = excluded.detail, job_id = coalesce(excluded.job_id, r.job_id),
        updated_at = now(),
        opened_at = CASE WHEN r.closed_at IS NULL THEN r.opened_at ELSE now() END,
        closed_at = NULL, close_detail = NULL;
$fn$;
REVOKE ALL ON FUNCTION public.d10_record_naob_identity_recheck_v1(uuid, text, text, text, jsonb, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_record_naob_identity_recheck_v1(uuid, text, text, text, jsonb, uuid) TO service_role;

-- p_slug null = every open question of this kind of the card
CREATE OR REPLACE FUNCTION public.d10_close_naob_identity_recheck_v1(p_lexeme_id uuid, p_kind text, p_slug text,
  p_detail jsonb)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'private' AS $fn$
DECLARE n integer;
BEGIN
  UPDATE private.d10_naob_identity_recheck_v1
  SET closed_at = now(), close_detail = coalesce(p_detail, '{}'::jsonb), updated_at = now()
  WHERE lexeme_id = p_lexeme_id AND kind = p_kind AND closed_at IS NULL
    AND (p_slug IS NULL OR slug = p_slug);
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END $fn$;
REVOKE ALL ON FUNCTION public.d10_close_naob_identity_recheck_v1(uuid, text, text, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_close_naob_identity_recheck_v1(uuid, text, text, jsonb) TO service_role;

-- ===== 6. get_job_problem_items_v1 (C-1206-07 text + reason naob_article_identity_recheck) =====
CREATE OR REPLACE FUNCTION public.get_job_problem_items_v1(p_job_id uuid)
 RETURNS TABLE(lemma text, kind text, reason text, detail text, lexeme_id uuid)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_owner uuid;
  v_ids uuid[];
  v_page uuid[];
  v_i integer;
BEGIN
  SELECT j.user_id INTO v_owner FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id;
  IF NOT FOUND THEN RETURN; END IF;
  -- SQL Editor (session postgres), the service role, or the owner of the job
  IF session_user NOT IN ('postgres', 'supabase_admin') AND auth.role() IS DISTINCT FROM 'service_role'
     AND v_owner IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'JOB_NOT_OWNED';
  END IF;

  CREATE TEMP TABLE IF NOT EXISTS d10_jp_items(item_id uuid, lemma text, kind text, card uuid, stage text, summary jsonb) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS d10_jp_out(lemma text, kind text, reason text, detail text, lexeme_id uuid) ON COMMIT DROP;
  TRUNCATE d10_jp_items; TRUNCATE d10_jp_out;

  INSERT INTO d10_jp_items
  SELECT i.id, coalesce(e.lemma, l.lemma, i.normalized_lemma),
    CASE WHEN i.expression_id IS NOT NULL OR l.pos = 'expression' THEN 'expression' ELSE 'word' END,
    coalesce(i.lexeme_id, e.lexeme_id), i.current_stage, coalesce(i.result_summary, '{}'::jsonb)
  FROM public.lexeme_processing_items i
  LEFT JOIN public.expression_catalog e ON e.id = i.expression_id
  LEFT JOIN public.lexemes l ON l.id = i.lexeme_id
  WHERE i.job_id = p_job_id;

  -- 1) stopped before the card became a learning card
  INSERT INTO d10_jp_out
  SELECT it.lemma, it.kind,
    CASE
      WHEN it.summary->>'admission_status' = 'pos_unverified' OR it.summary->>'admission_reason' LIKE '%POS%' THEN 'pos_unconfirmed'
      WHEN it.summary->>'admission_status' = 'not_found_anywhere' THEN 'not_found'
      -- C-1206-03: a source did not answer after its attempts (never "not confirmed"); detail = the sources
      WHEN it.summary->>'admission_reason' = 'SOURCE_CHECK_INCOMPLETE' THEN 'check_incomplete'
      -- C-1206-07: a confirmed expression that could not take the expression route (never "not confirmed")
      WHEN it.summary->>'admission_reason' = 'EXPRESSION_ROUTE_MISSING' THEN 'expression_route_missing'
      ELSE 'not_confirmed' END,
    CASE WHEN it.summary->>'admission_reason' = 'SOURCE_CHECK_INCOMPLETE'
           AND jsonb_typeof(it.summary->'incomplete_sources') = 'array'
           AND jsonb_array_length(it.summary->'incomplete_sources') > 0
         THEN 'SOURCE_CHECK_INCOMPLETE: ' || (SELECT string_agg(x, ', ') FROM jsonb_array_elements_text(it.summary->'incomplete_sources') x)
         ELSE it.summary->>'admission_reason' END, it.card
  FROM d10_jp_items it WHERE it.stage = 'admission_gate';

  -- 1b) C-1113-18: an existing card linked by the grey path whose part of speech no dictionary confirms any more
  INSERT INTO d10_jp_out
  SELECT it.lemma, it.kind, 'pos_unconfirmed', 'POS_NOT_CONFIRMED_BY_FRESH_SOURCES', it.card
  FROM d10_jp_items it
  WHERE it.stage <> 'admission_gate' AND (it.summary->>'card_pos_not_confirmed') = 'true';

  -- 1c) C-1113-21: existing card not found in any source (turned grey) / card left as it was because a source failed
  INSERT INTO d10_jp_out
  SELECT it.lemma, it.kind,
    CASE WHEN (it.summary->>'card_not_found_anywhere') = 'true' THEN 'card_not_found' ELSE 'check_incomplete' END,
    CASE WHEN (it.summary->>'card_not_found_anywhere') = 'true' THEN 'CARD_NOT_FOUND_IN_ANY_SOURCE'
         ELSE 'SOURCE_CHECK_INCOMPLETE_CARD_KEPT' END,
    coalesce(it.card, CASE WHEN coalesce(it.summary->>'card_lexeme_id', '') ~ '^[0-9a-f-]{36}$'
                           THEN (it.summary->>'card_lexeme_id')::uuid END)
  FROM d10_jp_items it
  WHERE ((it.summary->>'card_not_found_anywhere') = 'true' OR (it.summary->>'card_check_incomplete') = 'true')
    -- C-1206-03: already listed by 1) as check_incomplete
    AND NOT (it.stage = 'admission_gate' AND it.summary->>'admission_reason' = 'SOURCE_CHECK_INCOMPLETE');

  -- 1d) C-1113-22: R9 -> R8 (card hidden) / R8 -> R9 (card restored) in this job; R9 card whose article a guard
  -- now skips (card kept, for review)
  INSERT INTO d10_jp_out
  SELECT l.lemma, 'word',
    CASE WHEN k.state = 'hidden' AND k.job_id = p_job_id THEN 'r9_hidden' ELSE 'r9_restored' END,
    CASE WHEN k.state = 'hidden' AND k.job_id = p_job_id THEN 'R9_HIDDEN_SAME_FORMS_AS_MAIN_ARTICLE_' || k.article_id
         ELSE 'R9_RESTORED_OWN_FORMS_ARTICLE_' || k.article_id END,
    k.hidden_lexeme_id
  FROM private.d10_lexeme_merge_links_v1 k
  JOIN public.lexemes l ON l.id = k.hidden_lexeme_id
  WHERE (k.state = 'hidden' AND k.job_id = p_job_id) OR (k.state = 'restored' AND k.restored_job_id = p_job_id);
  INSERT INTO d10_jp_out
  SELECT ol.lemma, 'word', 'r9_review', 'R9_ARTICLE_SKIPPED_BY_GUARD_' || coalesce(d.evidence->>'reason', '') || '_' || d.article_id,
    ol.id
  FROM private.d10_homograph_article_decisions_v1 d
  JOIN private.authoritative_morphology_article_bindings_v2 ob ON ob.article_id = d.article_id AND ob.is_active
  JOIN public.lexemes ol ON ol.id = ob.lexeme_id AND coalesce(ol.homograph_key, '') <> ''
  JOIN public.lexemes m ON m.id = d.main_lexeme_id AND m.lemma = ol.lemma AND m.pos = ol.pos
  WHERE d.job_id = p_job_id AND d.decision = 'skipped';

  -- 2) enrichment steps that ended without a result
  INSERT INTO d10_jp_out
  SELECT it.lemma, it.kind,
    CASE
      -- C-1206-07: the review answer was not one verdict about this item - a protocol error, not a refusal of the content
      WHEN s.last_error LIKE '%AI_REVIEW_PROTOCOL_ERROR%' THEN 'ai_review_protocol_error'
      -- C-1117-08: the main sense could not be chosen because of an unknown / unclassified Ordbokene label
      WHEN s.last_error LIKE '%label_block%' THEN 'ordbokene_label_unclassified'
      -- C-1117-27: no justified main sense / a sense outside the card's basis; the detail says what the AI named
      WHEN s.last_error ~ 'AI_MAIN_SENSE_UNDETERMINED|AI_SENSE_REF_UNKNOWN|AI_SENSE_AMBIGUOUS' THEN 'ai_main_sense_undetermined'
      -- C-1116-05: the review approved the translation, only the example part failed
      WHEN s.last_error LIKE '%AI_EXAMPLE_REVIEW_REJECTED%' AND s.last_error NOT LIKE '%AI_POS_SENSE_REVIEW_REJECTED%' THEN 'ai_example_rejected'
      WHEN s.outcome_code = 'ai_review_rejected' THEN 'ai_rejected'
      WHEN s.last_error LIKE '%AI_EXAMPLE_HIGHLIGHTS_INVALID%' THEN 'ai_example_highlight'
      WHEN s.last_error LIKE '%SELECTED_BM_ARTICLE_REQUIRED%' THEN 'no_unique_article'
      WHEN s.last_error LIKE '%AI_POS_SENSE_REVIEW_REJECTED%' THEN 'ai_rejected'
      ELSE 'enrichment_error' END,
    CASE WHEN nullif(rv.data#>>'{refusal,code}','') IS NOT NULL THEN
      jsonb_build_object('code',coalesce(rv.data->>'error',s.outcome_code),'refusal',rv.data->'refusal')::text
    ELSE
    s.chain || ': ' || coalesce(substring(s.last_error FROM '([A-Z][A-Z0-9_]{5,})'), s.outcome_code, s.status)
      -- C-1116-05: the reviewer's own words (C-1116-04 keeps them in the journal) instead of only the code
      || coalesce(' - ' || substring(s.last_error FROM 'review_reason\\\\?":\\s*\\\\?"([^"\\\\]{1,250})'), '')
      -- C-1117-08: the label(s) that stood in the way of the main sense ("code@sense")
      || coalesce(' [' || substring(s.last_error FROM 'label_block\\\\?":\\s*\\\\?"([^"\\\\]{1,250})') || ']', '')
      -- C-1117-27: what stood behind a main-sense refusal of the card (kept with its refusal, C-1117-25)
      || coalesce(' {' || diag.text || '}', '')
    END,
    it.card
  FROM private.d10_job_enrichment_item_state_v1 s
  JOIN d10_jp_items it ON it.item_id = s.item_id
  LEFT JOIN LATERAL (SELECT private.d10_ai_review_snapshot_v1(s.result_evidence,s.last_error) AS data) rv ON true
  LEFT JOIN LATERAL (
    SELECT concat_ws('; ',
        'named: ' || coalesce((SELECT string_agg(x, ', ') FROM jsonb_array_elements_text(d.v -> 'proposed_sense_refs') x), '-'),
        'previous: ' || coalesce(d.v ->> 'previous_main_sense',
          (d.v -> 'previous_main_sense_skipped' ->> 'ref') || ' (not used: ' || (d.v -> 'previous_main_sense_skipped' ->> 'reason') || ')', '-'),
        'allowed: ' || coalesce((SELECT string_agg(a, ', ') FROM (SELECT a FROM jsonb_array_elements_text(d.v -> 'allowed_refs') a LIMIT 8) aa), '-'),
        'default: ' || coalesce(d.v ->> 'default_main_sense', '-')) AS text
    FROM (SELECT coalesce(rv.data->'sense_diagnostic',
      (SELECT r.detail#>'{review,sense_diagnostic}' FROM private.d10_ai_review_rejections_v1 r
        WHERE r.lexeme_id=it.card AND r.job_id=p_job_id)) AS v) d
    WHERE s.last_error ~ 'AI_MAIN_SENSE_UNDETERMINED|AI_SENSE_REF_UNKNOWN|AI_SENSE_AMBIGUOUS'
  ) diag ON true
  WHERE s.job_id = p_job_id
    AND (s.status = 'failed' OR (s.status = 'no_data' AND (s.outcome_code = 'ai_review_rejected'
         OR s.last_error LIKE '%SELECTED_BM_ARTICLE_REQUIRED%' OR s.last_error LIKE '%AI_%')))
    -- C-1113-23: an AI rejection that a later step of this job made good (a translation written after the job
    -- started, e.g. by the completion auditor) is not a problem any more ("brenne av")
    -- C-1201-05: also an AI call cut by the caller timeout whose card got its translation later in this job
    AND NOT ((s.status = 'no_data' OR (s.status = 'failed' AND s.outcome_code = 'retryable_batch_error'
             AND s.chain IN ('authoritative_ai_fallback', 'expression_ai_fallback'))) AND EXISTS (
      SELECT 1 FROM public.lexeme_processing_items pi
      JOIN public.entity_translations t
        ON (pi.expression_id IS NOT NULL AND t.expression_id = pi.expression_id)
        OR (pi.expression_id IS NULL AND pi.lexeme_id IS NOT NULL AND t.lexeme_id = pi.lexeme_id)
      WHERE pi.id = s.item_id
        AND greatest(t.created_at, t.updated_at) >= (SELECT j.created_at FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id)
        -- C-1201-06: a G7 "unconfirmed" mark of an old row made in this job is not a translation written in this job
        AND coalesce((t.enrichment_evidence -> 'g7_unconfirmed' ->> 'at')::timestamptz, '-infinity'::timestamptz)
            < (SELECT j.created_at FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id)));

  -- 3) the learning cards of the job as the app shows them now
  SELECT array_agg(DISTINCT it.card) INTO v_ids FROM d10_jp_items it
  JOIN public.lexemes l ON l.id = it.card
  WHERE it.stage <> 'admission_gate' AND l.is_learning_lexeme AND coalesce(l.dictionary_status, 'active') = 'active';
  IF v_ids IS NOT NULL THEN
    CREATE TEMP TABLE IF NOT EXISTS d10_jp_tr(lexeme_id uuid, language_code text) ON COMMIT DROP;
    CREATE TEMP TABLE IF NOT EXISTS d10_jp_ex(lexeme_id uuid, n bigint, example_text text, translation_uk text) ON COMMIT DROP;
    TRUNCATE d10_jp_tr; TRUNCATE d10_jp_ex;
    FOR v_i IN 0 .. (cardinality(v_ids) - 1) / 50 LOOP
      v_page := v_ids[v_i * 50 + 1 : v_i * 50 + 50];
      INSERT INTO d10_jp_tr SELECT t.lexeme_id, t.language_code
        FROM public.get_canonical_lexeme_translations_v1(v_page) t WHERE nullif(btrim(t.translation), '') IS NOT NULL;
      INSERT INTO d10_jp_ex SELECT x.lexeme_id, x.n, x.example_text, x.translation_uk
        FROM public.get_canonical_lexeme_examples_v1(v_page)
          WITH ORDINALITY AS x(lexeme_id, expression_id, id, example_text, translation_uk, source, cefr_level, enrichment_evidence, n);
    END LOOP;
    -- C-1201-02: all eligible NB examples, not only the chosen primary example.
    CREATE TEMP TABLE IF NOT EXISTS d10_jp_missing_examples(lexeme_id uuid,id uuid,example_text text,source text,sense_class text,is_reserve boolean) ON COMMIT DROP;
    TRUNCATE d10_jp_missing_examples;
    FOR v_i IN 0 .. (cardinality(v_ids)-1)/50 LOOP
      v_page:=v_ids[v_i*50+1:v_i*50+50];
      -- C-1201-02 v3: one sentence is one missing example, independently of source duplicates.
      WITH candidates AS MATERIALIZED (
        SELECT x.*,lower(regexp_replace(btrim(x.example_text),'\\s+',' ','g')) normalized_text
        FROM private.d10_card_example_candidates_v1(v_page) x
      )
      INSERT INTO d10_jp_missing_examples
      SELECT DISTINCT ON (x.lexeme_id,x.normalized_text)
        x.lexeme_id,x.id,x.example_text,x.source,x.sense_class,
        (EXISTS(SELECT 1 FROM candidates main WHERE main.lexeme_id=x.lexeme_id AND main.translated AND main.display_priority IN(0,1))) AS is_reserve
      FROM candidates x
      WHERE x.display_priority IS NOT NULL AND NOT x.translated
        AND NOT EXISTS(SELECT 1 FROM candidates accepted WHERE accepted.lexeme_id=x.lexeme_id
          AND accepted.translated AND accepted.display_priority IN (0,1)
          AND accepted.normalized_text=x.normalized_text)
      ORDER BY x.lexeme_id,x.normalized_text,
        CASE x.source WHEN 'lexin' THEN 0 WHEN 'ordbokene' THEN 1 ELSE 2 END,x.id;
    END LOOP;
    -- C-1201-03: one accepted main example makes extras reserves independently of attempted order; rejection evidence is retained.
    INSERT INTO d10_jp_out
    SELECT DISTINCT ON (x.lexeme_id) it.lemma,it.kind,'example_reserve',NULL,x.lexeme_id
    FROM d10_jp_missing_examples x JOIN d10_jp_items it ON it.card=x.lexeme_id
    WHERE x.is_reserve ORDER BY x.lexeme_id,it.item_id;
    INSERT INTO d10_jp_out
    SELECT DISTINCT ON (c.id, r.reason) coalesce(it.lemma, l.lemma), CASE WHEN l.pos = 'expression' THEN 'expression' ELSE 'word' END,
      r.reason, NULL, c.id
    FROM unnest(v_ids) AS c(id)
    JOIN public.lexemes l ON l.id = c.id
    LEFT JOIN d10_jp_items it ON it.card = c.id
    CROSS JOIN LATERAL (
      SELECT 'no_translation' AS reason WHERE NOT EXISTS (SELECT 1 FROM d10_jp_tr t WHERE t.lexeme_id = c.id AND t.language_code = 'uk')
      UNION ALL SELECT 'no_translation_en' WHERE NOT EXISTS (SELECT 1 FROM d10_jp_tr t WHERE t.lexeme_id = c.id AND t.language_code = 'en')
      UNION ALL SELECT 'no_example' WHERE NOT EXISTS (SELECT 1 FROM d10_jp_ex x WHERE x.lexeme_id = c.id AND nullif(btrim(x.example_text), '') IS NOT NULL)
      UNION ALL SELECT 'example_no_translation' WHERE EXISTS (
        SELECT 1 FROM d10_jp_missing_examples x WHERE x.lexeme_id=c.id AND NOT x.is_reserve)
    ) r;
  END IF;

  -- C-1201-02: promoted is not the same as published; never hide a missing expression card.
  INSERT INTO d10_jp_out
  SELECT DISTINCT it.lemma,'expression','expression_card_unpublished',
    'Confirmed expression has no active linked card',it.card
  FROM d10_jp_items it LEFT JOIN public.lexemes l ON l.id=it.card
  WHERE it.kind='expression' AND it.summary->>'promotion_status'='expression_promoted'
    AND (l.id IS NULL OR l.pos<>'expression' OR NOT l.is_learning_lexeme OR coalesce(l.dictionary_status,'active')<>'active');
  IF to_regclass('pg_temp.d10_jp_missing_examples') IS NOT NULL THEN
    UPDATE d10_jp_out o SET detail=jsonb_build_object('missing_count',x.n,'examples',x.examples,
      'status',CASE WHEN x.is_reserve THEN 'not_needed_primary_accepted' ELSE 'needs_review' END,
      'policy','one_translated_example')::text
    FROM (SELECT m.lexeme_id,m.is_reserve,count(*) n,jsonb_agg(jsonb_build_object('id',m.id,'example_nb',m.example_text,'source',m.source,'sense_class',m.sense_class,'rejection',(SELECT e.enrichment_evidence->'ai_translation_rejected' FROM public.entity_examples e WHERE e.id=m.id)) ORDER BY m.id) examples
      FROM d10_jp_missing_examples m GROUP BY m.lexeme_id,m.is_reserve) x
    WHERE o.reason=CASE WHEN x.is_reserve THEN 'example_reserve' ELSE 'example_no_translation' END AND o.lexeme_id=x.lexeme_id;
  END IF;

  -- C-1114-09: synonyms of stage 2 that were not processed in this job (parked for the next analysis) or that the
  -- resolver could not find
  INSERT INTO d10_jp_out
  SELECT c.target_text, CASE WHEN c.target_kind = 'expression' THEN 'expression' ELSE 'word' END,
    'synonym_unfinished', c.verification_evidence->>'stage2_unfinished_reason', NULL::uuid
  FROM public.synonym_candidate_queue c
  WHERE c.verification_evidence->>'stage2_unfinished' = p_job_id::text AND c.dispatch_status = 'awaiting_parent';
  INSERT INTO d10_jp_out
  SELECT c.target_text, CASE WHEN c.target_kind = 'expression' THEN 'expression' ELSE 'word' END,
    'synonym_not_found', c.verification_evidence->'stage_a'->>'reason', NULL::uuid
  FROM public.synonym_candidate_queue c
  WHERE c.source_job_id = p_job_id AND c.dispatch_status = 'not_dispatchable' AND c.stage1_status = 'needs_manual_review'
    AND c.verification_evidence ?| ARRAY['stage2_job', 'stage2_unfinished'];

  -- C-1117-03 (agreed 17.11.2026): the AI saw only part of the senses of a card (the list is limited for the request
  -- size) - not a silent cut: the card is listed with how many senses were shown of how many. Only translations
  -- written in this job (the review context keeps senses_truncated).
  INSERT INTO d10_jp_out
  SELECT DISTINCT it.lemma, it.kind, 'senses_truncated',
    (t.enrichment_evidence -> 'review' -> 'approved_proposal' -> 'context' -> 'senses_truncated')::text,
    CASE WHEN pi.expression_id IS NULL THEN it.card END
  FROM d10_jp_items it
  JOIN public.lexeme_processing_items pi ON pi.id = it.item_id
  JOIN public.entity_translations t
    ON (pi.expression_id IS NOT NULL AND t.expression_id = pi.expression_id)
    OR (pi.expression_id IS NULL AND it.card IS NOT NULL AND t.lexeme_id = it.card)
  WHERE t.enrichment_evidence -> 'review' -> 'approved_proposal' -> 'context' ? 'senses_truncated'
    AND greatest(t.created_at, t.updated_at) >= (SELECT j.created_at FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id);

  -- C-1117-07 (agreed 17.11.2026): an Ordbokene label unknown to the concept snapshot or not classified - the
  -- explanation is kept, the sense is not chosen automatically; listed so the snapshot can be completed. Only
  -- translations written in this job (the review context keeps ordbokene_labels_undecided).
  INSERT INTO d10_jp_out
  SELECT DISTINCT it.lemma, it.kind, 'ordbokene_label_unclassified',
    (t.enrichment_evidence -> 'review' -> 'approved_proposal' -> 'context' -> 'ordbokene_labels_undecided')::text,
    CASE WHEN pi.expression_id IS NULL THEN it.card END
  FROM d10_jp_items it
  JOIN public.lexeme_processing_items pi ON pi.id = it.item_id
  JOIN public.entity_translations t
    ON (pi.expression_id IS NOT NULL AND t.expression_id = pi.expression_id)
    OR (pi.expression_id IS NULL AND it.card IS NOT NULL AND t.lexeme_id = it.card)
  WHERE t.enrichment_evidence -> 'review' -> 'approved_proposal' -> 'context' ? 'ordbokene_labels_undecided'
    AND greatest(t.created_at, t.updated_at) >= (SELECT j.created_at FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id);


  -- C-1121-15 highlight_pending: approved text remains usable.
  INSERT INTO d10_jp_out
  SELECT DISTINCT it.lemma,it.kind,'highlight_pending',
    'Example and translation accepted; highlights await repair',
    CASE WHEN pi.expression_id IS NULL THEN it.card END
  FROM d10_jp_items it
  JOIN public.lexeme_processing_items pi ON pi.id=it.item_id
  JOIN public.entity_examples e ON
    (pi.expression_id IS NOT NULL AND e.expression_id=pi.expression_id)
    OR (pi.expression_id IS NULL AND e.lexeme_id=it.card)
  WHERE e.enrichment_evidence#>>'{review,highlight_review,status}'='pending'
    AND e.enrichment_evidence#>>'{review,status}'='accepted'
    AND greatest(e.created_at,e.updated_at)>=(SELECT j.created_at FROM public.lexeme_processing_jobs j WHERE j.id=p_job_id);


  -- C-1123-30 pos_unconfirmed fold: one row per grey card whose part of speech is not confirmed; its consequences
  -- are listed in the detail instead of separate rows
  WITH gone AS (
    DELETE FROM d10_jp_out o
    WHERE o.lexeme_id IS NOT NULL
      AND EXISTS (SELECT 1 FROM d10_jp_out p WHERE p.reason = 'pos_unconfirmed' AND p.lexeme_id = o.lexeme_id)
      AND (o.reason IN ('no_translation', 'no_translation_en', 'no_example', 'example_no_translation')
           OR (o.reason IN ('ai_rejected', 'no_unique_article', 'enrichment_error')
               AND coalesce(o.detail, '') ~ 'SELECTED_BM_ARTICLE_REQUIRED|POS_SCOPED_SOURCE_MISSING'))
    RETURNING o.lexeme_id, o.reason)
  UPDATE d10_jp_out p SET detail = coalesce(p.detail, '') || ' | also: ' || g.list
  FROM (SELECT gg.lexeme_id, string_agg(DISTINCT gg.reason, ', ' ORDER BY gg.reason) list FROM gone gg GROUP BY gg.lexeme_id) g
  WHERE p.reason = 'pos_unconfirmed' AND p.lexeme_id = g.lexeme_id;

  -- C-1201-03: an explicit empty-answer refusal is the root; missing fields stay in its detail.
  WITH roots AS (
    SELECT DISTINCT o.lexeme_id FROM d10_jp_out o
    WHERE o.reason='ai_rejected' AND o.lexeme_id IS NOT NULL
      AND o.detail LIKE '{%'
      AND private.d10_report_json_v1(o.detail)->>'code'='AI_NO_TRANSLATION_RETURNED'
      AND nullif(private.d10_report_json_v1(o.detail)#>>'{refusal,code}','') IS NOT NULL
  ), missing AS (
    DELETE FROM d10_jp_out o USING roots r WHERE o.lexeme_id=r.lexeme_id
      AND o.reason IN('no_translation','no_translation_en','no_example') RETURNING o.lexeme_id,o.reason
  )
  UPDATE d10_jp_out o SET detail=(private.d10_report_json_v1(o.detail)||jsonb_build_object('missing_fields',m.fields))::text
  FROM (SELECT q.lexeme_id,jsonb_agg(DISTINCT q.reason) fields FROM missing q GROUP BY q.lexeme_id) m
  WHERE o.lexeme_id=m.lexeme_id AND o.reason='ai_rejected' AND o.detail LIKE '{%';

  -- C-1201-05 (decision 01.12): a reference card (training optional) without a Ukrainian translation is shown
  INSERT INTO d10_jp_out
  SELECT DISTINCT it.lemma, 'word', 'no_translation', 'reference card: training optional, no Ukrainian translation', l.id
  FROM d10_jp_items it JOIN public.lexemes l ON l.id = it.card
  WHERE it.stage <> 'admission_gate' AND l.dictionary_exclusion_reason = 'function_word_pos_reference'
    AND coalesce(l.dictionary_status, 'active') = 'active'
    AND NOT EXISTS (SELECT 1 FROM public.entity_translations t WHERE t.lexeme_id = l.id AND t.language_code = 'uk'
                    AND nullif(btrim(t.translation), '') IS NOT NULL)
    AND NOT EXISTS (SELECT 1 FROM d10_jp_out o WHERE o.lexeme_id = l.id AND o.reason = 'no_translation');

  -- C-1207-01: the NAOB article under a stored address is no longer proven to be the card's own (renumbering /
  -- another article / identity not determined). Nothing is disabled; the earlier data stay; listed per word.
  INSERT INTO d10_jp_out(lemma, kind, reason, detail, lexeme_id)
  SELECT DISTINCT ON (l.id) it.lemma, 'word', 'naob_article_identity_recheck',
    'NAOB article identity needs a recheck: ' || r.slug || ' (' || r.kind || ', ' || r.verdict || ')', l.id
  FROM d10_jp_items it JOIN public.lexemes l ON l.id = it.card
  JOIN private.d10_naob_identity_recheck_v1 r ON r.lexeme_id = l.id AND r.closed_at IS NULL
  WHERE NOT EXISTS (SELECT 1 FROM d10_jp_out o WHERE o.lexeme_id = l.id AND o.reason = 'naob_article_identity_recheck')
  ORDER BY l.id, r.updated_at DESC;

  RETURN QUERY SELECT DISTINCT o.lemma, o.kind, o.reason, o.detail, o.lexeme_id FROM d10_jp_out o
    ORDER BY o.reason, o.lemma;
END;
$function$;


-- Check (read-only)
SELECT 'archive saved (2 functions)' AS object,
  (SELECT count(*) FROM private.d10_function_archive_v1 WHERE key LIKE 'c1207-01:%') = 2 AS ok
UNION ALL SELECT 'gloss columns (reference_slug, reference_anchor_id, stale_reason)',
  (SELECT count(*) FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'naob_expression_glosses'
     AND column_name IN ('reference_slug', 'reference_anchor_id', 'stale_reason')) = 3
UNION ALL SELECT 'publication v2 stores identity and supersedes proven other articles',
  pg_get_functiondef('public.d10_publish_naob_glosses_v2(text,timestamptz,text,integer,jsonb,boolean,boolean,jsonb)'::regprocedure)
    LIKE '%naob_article_identity_incompatible%'
UNION ALL SELECT 'R9 rebind under the card lock',
  pg_get_functiondef('public.d10_rebind_naob_homographs_v1(uuid,jsonb,uuid)'::regprocedure) LIKE '%d10_naob_homograph:%'
UNION ALL SELECT 'problem list reason naob_article_identity_recheck',
  pg_get_functiondef('public.get_job_problem_items_v1(uuid)'::regprocedure) LIKE '%naob_article_identity_recheck%'
UNION ALL SELECT 'problem list keeps the C-1206-07 reasons',
  pg_get_functiondef('public.get_job_problem_items_v1(uuid)'::regprocedure) LIKE '%expression_route_missing%';
