-- 20261127100000_d10_rewrite_run_ledger_v1 - R1 / R9 (27.11.2026, agreed): a full-base rewrite becomes MEASURABLE per card before anything in the processing
-- changes. Nothing here changes how a word is analysed or enriched.
--  * a run fixes its composition at the start: every active card (lexeme_id; for an expression card also each
--    expression_id of its catalog entries), with its state at the start (Ukrainian translation, Norwegian example);
--  * the word lists of the run are built from that composition (each lemma once - the word-list analysis gives all
--    parts of speech and homograph cards of a lemma), in batches to paste into "Check" (word list: the skip rule of
--    08.11 does not apply there);
--  * the report counts ONLY the jobs of the run (created between its start and its end) and shows per card, separately:
--      item created  - an item of a run job carries this lexeme_id / one of its expression_ids;
--      enrichment    - that item has enrichment chain records;
--      result        - the Ukrainian translation / Norwegian example refreshed in the run (written, or reviewed again)
--                      and its origin (Lexin pair / manual / AI), or the refusal mark of the run, or nothing.
--    A card whose lemma was in the lists but that got no item (a second homograph card, an expression catalog entry
--    the analysis did not reach) is shown as such - a measurable miss, not a silent one.
-- Tables private.d10_rewrite_run_v1 / private.d10_rewrite_run_card_v1; functions d10_rewrite_run_create_v1,
-- d10_rewrite_run_lists_v1, d10_rewrite_run_finish_v1, d10_rewrite_run_report_v1, d10_rewrite_run_summary_v1.
-- Use: create the run right before the pilot / full rewrite; read the report per batch (light), the summary per run.
BEGIN;

CREATE TABLE IF NOT EXISTS private.d10_rewrite_run_v1 (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  label text NOT NULL,
  started_at timestamptz NOT NULL DEFAULT now(),
  finished_at timestamptz,
  note text
);
CREATE TABLE IF NOT EXISTS private.d10_rewrite_run_card_v1 (
  run_id uuid NOT NULL REFERENCES private.d10_rewrite_run_v1(id) ON DELETE CASCADE,
  lexeme_id uuid NOT NULL,
  expression_id uuid,
  lemma text NOT NULL,
  pos text,
  homograph_key text,
  had_uk boolean NOT NULL,
  had_example boolean NOT NULL,
  batch integer
);
CREATE UNIQUE INDEX IF NOT EXISTS d10_rewrite_run_card_v1_key
  ON private.d10_rewrite_run_card_v1 (run_id, lexeme_id, coalesce(expression_id, '00000000-0000-0000-0000-000000000000'::uuid));
ALTER TABLE private.d10_rewrite_run_v1 ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.d10_rewrite_run_card_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.d10_rewrite_run_v1, private.d10_rewrite_run_card_v1 FROM PUBLIC, anon, authenticated;

-- create a run: the composition = every active card (hidden / excluded cards are not part of it)
CREATE OR REPLACE FUNCTION public.d10_rewrite_run_create_v1(p_label text, p_batch_size integer DEFAULT 40)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog, public, private AS $f$
DECLARE v_run uuid; v_cards integer; v_rows integer; v_batches integer;
BEGIN
  IF coalesce(btrim(p_label), '') = '' THEN RAISE EXCEPTION 'REWRITE_RUN_LABEL_REQUIRED'; END IF;
  INSERT INTO private.d10_rewrite_run_v1 (label) VALUES (btrim(p_label)) RETURNING id INTO v_run;
  INSERT INTO private.d10_rewrite_run_card_v1 (run_id, lexeme_id, expression_id, lemma, pos, homograph_key, had_uk, had_example)
  SELECT v_run, l.id, x.id, l.lemma, l.pos, nullif(l.homograph_key, ''),
    EXISTS (SELECT 1 FROM public.entity_translations t
            WHERE t.language_code = 'uk' AND nullif(btrim(t.translation), '') IS NOT NULL
              AND ((t.lexeme_id = l.id AND t.expression_id IS NULL) OR (x.id IS NOT NULL AND t.expression_id = x.id))),
    EXISTS (SELECT 1 FROM public.entity_examples e
            WHERE e.language_code = 'nb' AND e.example_text ~ '[[:alpha:]]'
              AND ((e.lexeme_id = l.id AND e.expression_id IS NULL) OR (x.id IS NOT NULL AND e.expression_id = x.id)))
  FROM public.lexemes l
  LEFT JOIN public.expression_catalog x ON l.pos = 'expression' AND x.lexeme_id = l.id
  WHERE coalesce(l.dictionary_status, 'active') <> 'excluded';
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  -- batches by distinct lemma (all parts of speech and homograph cards of a lemma go into the same batch)
  WITH lem AS (
    SELECT lower(btrim(lemma)) k, row_number() OVER (ORDER BY lower(btrim(lemma))) - 1 n
    FROM (SELECT DISTINCT lemma FROM private.d10_rewrite_run_card_v1 WHERE run_id = v_run) q
    GROUP BY lower(btrim(lemma)))
  UPDATE private.d10_rewrite_run_card_v1 c SET batch = (lem.n / greatest(coalesce(p_batch_size, 40), 1))::integer + 1
  FROM lem WHERE c.run_id = v_run AND lower(btrim(c.lemma)) = lem.k;
  SELECT count(DISTINCT lexeme_id), max(batch) INTO v_cards, v_batches FROM private.d10_rewrite_run_card_v1 WHERE run_id = v_run;
  RETURN jsonb_build_object('run_id', v_run, 'cards', v_cards, 'rows', v_rows, 'batches', v_batches);
END $f$;

-- the word list of one batch (one lemma per line, the card's own spelling)
CREATE OR REPLACE FUNCTION public.d10_rewrite_run_lists_v1(p_run_id uuid, p_batch integer)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO pg_catalog, public, private AS $f$
  SELECT string_agg(lemma, E'\n' ORDER BY lower(btrim(lemma)))
  FROM (SELECT DISTINCT ON (lower(btrim(lemma))) lemma FROM private.d10_rewrite_run_card_v1
        WHERE run_id = p_run_id AND batch = p_batch ORDER BY lower(btrim(lemma)), lemma) q
$f$;

CREATE OR REPLACE FUNCTION public.d10_rewrite_run_finish_v1(p_run_id uuid)
RETURNS timestamptz LANGUAGE sql SECURITY DEFINER SET search_path TO pg_catalog, public, private AS $f$
  UPDATE private.d10_rewrite_run_v1 SET finished_at = coalesce(finished_at, now()) WHERE id = p_run_id RETURNING finished_at
$f$;

-- per-card report of a run (only the jobs created between start and end of the run)
CREATE OR REPLACE FUNCTION public.d10_rewrite_run_report_v1(p_run_id uuid, p_batch integer DEFAULT NULL)
RETURNS TABLE(batch integer, lexeme_id uuid, expression_id uuid, lemma text, pos text, homograph_key text,
  item_created boolean, reached_enrichment boolean, chains_open integer, uk_result text, example_result text,
  refusal text, had_uk boolean, had_example boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO pg_catalog, public, private AS $f$
  WITH run AS (SELECT r.id, r.started_at, coalesce(r.finished_at, now()) ended FROM private.d10_rewrite_run_v1 r WHERE r.id = p_run_id),
  jobs AS (SELECT j.id FROM public.lexeme_processing_jobs j, run WHERE j.created_at >= run.started_at AND j.created_at <= run.ended),
  rc AS (SELECT c.* FROM private.d10_rewrite_run_card_v1 c WHERE c.run_id = p_run_id AND (p_batch IS NULL OR c.batch = p_batch)),
  it AS (
    SELECT i.id, i.job_id, coalesce(i.lexeme_id, x.lexeme_id) card_id, i.expression_id
    FROM public.lexeme_processing_items i JOIN jobs ON jobs.id = i.job_id
    LEFT JOIN public.expression_catalog x ON x.id = i.expression_id),
  st AS (
    SELECT s.item_id, count(*) n, count(*) FILTER (WHERE s.status IN ('processing', 'retry')) open
    FROM private.d10_job_enrichment_item_state_v1 s JOIN jobs ON jobs.id = s.job_id GROUP BY s.item_id)
  SELECT rc.batch, rc.lexeme_id, rc.expression_id, rc.lemma, rc.pos, rc.homograph_key,
    EXISTS (SELECT 1 FROM it WHERE it.card_id = rc.lexeme_id AND (rc.expression_id IS NULL OR it.expression_id IS NULL OR it.expression_id = rc.expression_id)),
    EXISTS (SELECT 1 FROM it JOIN st ON st.item_id = it.id WHERE it.card_id = rc.lexeme_id AND (rc.expression_id IS NULL OR it.expression_id IS NULL OR it.expression_id = rc.expression_id)),
    coalesce((SELECT sum(st.open)::integer FROM it JOIN st ON st.item_id = it.id WHERE it.card_id = rc.lexeme_id AND (rc.expression_id IS NULL OR it.expression_id IS NULL OR it.expression_id = rc.expression_id)), 0),
    -- the Ukrainian translation refreshed in the run: its origin, or "kept (not refreshed)", or none
    coalesce((SELECT CASE t.source WHEN 'lexin' THEN 'Lexin pair' WHEN 'manual_verified' THEN 'manual'
                WHEN 'ai_fallback' THEN 'AI ' || CASE WHEN t.enrichment_evidence ->> 'status' ILIKE '%no_article%'
                    OR t.enrichment_evidence ->> 'status' ILIKE '%no_definition%' THEN '(≈ / no article)' ELSE '(reviewed)' END
                ELSE t.source END
              FROM public.entity_translations t, run
              WHERE t.language_code = 'uk' AND nullif(btrim(t.translation), '') IS NOT NULL
                AND ((t.lexeme_id = rc.lexeme_id AND t.expression_id IS NULL) OR (rc.expression_id IS NOT NULL AND t.expression_id = rc.expression_id))
                AND (greatest(t.created_at, t.updated_at) >= run.started_at
                     OR (t.enrichment_evidence #>> '{review,reviewed_at}')::timestamptz >= run.started_at)
              ORDER BY CASE t.source WHEN 'manual_verified' THEN 0 WHEN 'lexin' THEN 1 WHEN 'ai_fallback' THEN 2 ELSE 3 END,
                       t.translation_rank NULLS LAST LIMIT 1),
             CASE WHEN EXISTS (SELECT 1 FROM public.entity_translations t
                    WHERE t.language_code = 'uk' AND nullif(btrim(t.translation), '') IS NOT NULL
                      AND ((t.lexeme_id = rc.lexeme_id AND t.expression_id IS NULL) OR (rc.expression_id IS NOT NULL AND t.expression_id = rc.expression_id)))
                  THEN 'kept (not refreshed in run)' ELSE 'none' END),
    -- a Norwegian example with a Ukrainian translation refreshed in the run (written, carried or reviewed again)
    coalesce((SELECT CASE e.source WHEN 'lexin' THEN CASE WHEN e.enrichment_evidence ? 'ai_translation'
                       THEN 'Lexin sentence, AI translation' || CASE WHEN e.enrichment_evidence -> 'ai_translation' ? 'carried_over_at'
                         THEN ' carried (not reviewed in run)' ELSE '' END ELSE 'Lexin pair' END
                     WHEN 'ai_fallback' THEN 'AI example' ELSE e.source END
              FROM public.entity_examples e, run
              WHERE e.language_code = 'nb' AND coalesce(e.translation_uk, '') ~ '[[:alpha:]]'
                AND ((e.lexeme_id = rc.lexeme_id AND e.expression_id IS NULL) OR (rc.expression_id IS NOT NULL AND e.expression_id = rc.expression_id))
                AND greatest(e.created_at, e.updated_at) >= run.started_at
              ORDER BY CASE e.source WHEN 'manual_verified' THEN 0 WHEN 'lexin' THEN 1 ELSE 2 END LIMIT 1),
             CASE WHEN EXISTS (SELECT 1 FROM public.entity_examples e
                    WHERE e.language_code = 'nb' AND coalesce(e.translation_uk, '') ~ '[[:alpha:]]'
                      AND ((e.lexeme_id = rc.lexeme_id AND e.expression_id IS NULL) OR (rc.expression_id IS NOT NULL AND e.expression_id = rc.expression_id)))
                  THEN 'kept (not refreshed in run)' ELSE 'none' END),
    (SELECT r.reason FROM private.d10_ai_review_rejections_v1 r, run WHERE r.lexeme_id = rc.lexeme_id AND r.recorded_at >= run.started_at),
    rc.had_uk, rc.had_example
  FROM rc
$f$;

-- summary of a run: counts per outcome class
CREATE OR REPLACE FUNCTION public.d10_rewrite_run_summary_v1(p_run_id uuid, p_batch integer DEFAULT NULL)
RETURNS TABLE(outcome text, uk_result text, example_result text, cards bigint, sample text[])
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO pg_catalog, public, private AS $f$
  SELECT CASE WHEN NOT r.item_created THEN '1 no item in the run'
              WHEN NOT r.reached_enrichment THEN '2 item, no enrichment'
              WHEN r.chains_open > 0 THEN '3 enrichment still running'
              WHEN r.refusal IS NOT NULL THEN '4 refused: ' || r.refusal
              ELSE '5 enrichment done' END,
         r.uk_result, r.example_result, count(*), (array_agg(r.lemma || '/' || coalesce(r.pos, '-') || coalesce(' ' || r.homograph_key, '') ORDER BY r.lemma))[1:5]
  FROM public.d10_rewrite_run_report_v1(p_run_id, p_batch) r
  GROUP BY 1, 2, 3 ORDER BY 1, 4 DESC
$f$;

REVOKE ALL ON FUNCTION public.d10_rewrite_run_create_v1(text, integer), public.d10_rewrite_run_lists_v1(uuid, integer),
  public.d10_rewrite_run_finish_v1(uuid), public.d10_rewrite_run_report_v1(uuid, integer),
  public.d10_rewrite_run_summary_v1(uuid, integer) FROM PUBLIC, anon, authenticated;

COMMIT;
