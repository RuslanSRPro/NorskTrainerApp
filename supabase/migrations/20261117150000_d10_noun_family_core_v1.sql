-- 20261117150000_d10_noun_family_core_v1.sql
-- C-1117-11 (agreed 17.11.2026): the Lexeme 360 family of a NOUN, after the verb-only rule of 14.10.2026.
-- A noun root (stage-1 word, Ordbokene article as for verbs) gets its family in stage 2, like a verb, but an
-- expression joins only when BOTH hold:
--   1. it is a confirmed whole unit with its OWN explanation (Ordbokene sub-article / NAOB expression), and
--   2. the noun is its semantic core: the expression classifier answered "core" for this noun, and the expression is
--      not a proverb (new category 'proverb', label "Прислів'я"). Proverbs stay in the catalog and in search.
-- An expression not yet classified waits (the classifier runs after a job and every 5 minutes): quality first.
-- Changes:
--   * category 'proverb' allowed; queue reason 'recheck_noun';
--   * private.d10_expr_noun_core_v1: the classifier's answer per (expression, noun);
--   * private.d10_expr_noun_roots_v1, private.d10_family_member_ok_v1; public.d10_expr_category_lease_v2 (the v1
--     lease plus the nouns of each item); public.d10_expr_noun_core_record_v1;
--   * d10_family_dictionary_roots_page_v3 and d10_inject_verified_job_family_page_v1: verb OR noun roots, the
--     member check for noun roots (verb roots unchanged);
--   * the expressions already bound to nouns are queued for the classifier (category + noun core).
-- Guard: stops if the two live family functions are not the ones of 20261114130000 (whitespace ignored).
BEGIN;

DO $guard$
DECLARE v_key text;
BEGIN
  SELECT md5(regexp_replace(p.prosrc, '\s+', '', 'g')) INTO v_key FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public' AND p.proname = 'd10_family_dictionary_roots_page_v3';
  IF v_key IS DISTINCT FROM 'f6a80d31761f99bcf10f1323e94b3ffc' THEN
    RAISE EXCEPTION 'BASE_CHANGED: d10_family_dictionary_roots_page_v3 key %', v_key;
  END IF;
  SELECT md5(regexp_replace(p.prosrc, '\s+', '', 'g')) INTO v_key FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public' AND p.proname = 'd10_inject_verified_job_family_page_v1';
  IF v_key IS DISTINCT FROM '7645e883770bb81307342ef69cd017f9' THEN
    RAISE EXCEPTION 'BASE_CHANGED: d10_inject_verified_job_family_page_v1 key %', v_key;
  END IF;
END
$guard$;

-- the categories the AI may choose: + proverb
CREATE OR REPLACE FUNCTION private.d10_expr_category_allowed_v1(p text)
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
  SELECT p = ANY (ARRAY['idiom', 'fixed_expression', 'collocation', 'particle_verb', 'prepositional_verb',
    'lexical_reflexive', 'reflexive_particle_verb', 'time_expression', 'conversation_phrase', 'discourse_marker',
    'proverb'])
$$;

-- queue reason recheck_noun (handled like recheck_legacy by the record function)
DO $c$
DECLARE v_name text;
BEGIN
  SELECT c.conname INTO v_name FROM pg_constraint c
  WHERE c.conrelid = 'private.d10_expr_category_queue_v1'::regclass AND c.contype = 'c'
    AND pg_get_constraintdef(c.oid) LIKE '%recheck_legacy%';
  IF v_name IS NOT NULL THEN EXECUTE format('ALTER TABLE private.d10_expr_category_queue_v1 DROP CONSTRAINT %I', v_name); END IF;
END
$c$;
ALTER TABLE private.d10_expr_category_queue_v1 ADD CONSTRAINT d10_expr_category_queue_v1_reason_v2
  CHECK (reason IN ('missing', 'recheck_legacy', 'recheck_noun'));

CREATE TABLE IF NOT EXISTS private.d10_expr_noun_core_v1 (
  expression_id uuid NOT NULL REFERENCES public.expression_catalog(id) ON DELETE CASCADE,
  root_lexeme_id uuid NOT NULL REFERENCES public.lexemes(id) ON DELETE CASCADE,
  is_core boolean NOT NULL,
  confidence text,
  model text,
  decided_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (expression_id, root_lexeme_id)
);
ALTER TABLE private.d10_expr_noun_core_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.d10_expr_noun_core_v1 FROM PUBLIC;
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    EXECUTE 'REVOKE ALL ON private.d10_expr_noun_core_v1 FROM anon, authenticated';
  END IF;
END $$;

-- the nouns an expression is bound to as a family member (Ordbokene / NAOB parent article)
CREATE OR REPLACE FUNCTION private.d10_expr_noun_roots_v1(p_expression_id uuid)
RETURNS TABLE(root_lexeme_id uuid, lemma text) LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public, private AS $$
  SELECT DISTINCT l.id, l.lemma
  FROM private.lexeme360_expression_roots_v1 b
  JOIN public.lexemes l ON l.id = b.root_lexeme_id AND l.pos = 'noun'
  WHERE b.expression_id = p_expression_id AND b.source_kind IN ('ordbokene_parent_article', 'naob_parent_article')
$$;

-- a family member of a root: a verb root as before; a noun root only with an own explanation, not a proverb, and
-- the classifier's "core" answer for this noun
CREATE OR REPLACE FUNCTION private.d10_family_member_ok_v1(p_root_pos text, p_root_lexeme_id uuid, p_expression_id uuid)
RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public, private AS $$
DECLARE e record;
BEGIN
  IF p_root_pos = 'verb' THEN RETURN true; END IF;
  IF p_root_pos IS DISTINCT FROM 'noun' THEN RETURN false; END IF;
  SELECT x.raw_sources, x.category INTO e FROM public.expression_catalog x WHERE x.id = p_expression_id;
  IF NOT FOUND OR e.category IS NOT DISTINCT FROM 'proverb' THEN RETURN false; END IF;
  IF NOT ((e.raw_sources ->> 'source' = 'Ordbokene' AND e.raw_sources ->> 'source_type' = 'sub_article'
           AND nullif(btrim(e.raw_sources ->> 'definition_preview'), '') IS NOT NULL)
       OR (e.raw_sources ->> 'source' = 'NAOB' AND e.raw_sources ->> 'source_type' = 'uttrykk'
           AND jsonb_typeof(e.raw_sources -> 'glosses') = 'array'
           AND EXISTS (SELECT 1 FROM jsonb_array_elements(e.raw_sources -> 'glosses') g
                       WHERE g ->> 'type' = 'direct' AND nullif(btrim(g ->> 'gloss'), '') IS NOT NULL))) THEN
    RETURN false;
  END IF;
  RETURN EXISTS (SELECT 1 FROM private.d10_expr_noun_core_v1 c
                 WHERE c.expression_id = p_expression_id AND c.root_lexeme_id = p_root_lexeme_id AND c.is_core);
END $$;

CREATE OR REPLACE FUNCTION public.d10_expr_category_lease_v2(p_limit integer, p_job_id uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, private AS $$
DECLARE
  v_cfg private.d10_expr_category_config_v1;
  v_left integer;
  v_items jsonb;
BEGIN
  SELECT * INTO v_cfg FROM private.d10_expr_category_config_v1;
  v_left := greatest(v_cfg.daily_item_limit - (SELECT count(*) FROM private.d10_expr_category_queue_v1
             WHERE finished_at > now() - interval '24 hours' AND status IN ('done', 'review')), 0);
  IF NOT v_cfg.enabled OR v_left = 0 THEN
    RETURN jsonb_build_object('ok', true, 'items', '[]'::jsonb, 'enabled', v_cfg.enabled, 'daily_left', v_left);
  END IF;
  WITH pick AS (
    SELECT q.expression_id FROM private.d10_expr_category_queue_v1 q
    WHERE (q.status = 'pending' OR (q.status = 'leased' AND q.lease_until < now())) AND q.attempts < 3
    ORDER BY (p_job_id IS NOT NULL AND EXISTS (SELECT 1 FROM public.lexeme_processing_items i
               WHERE i.job_id = p_job_id AND i.expression_id = q.expression_id)) DESC,
             (q.reason = 'missing') DESC, q.requested_at
    LIMIT least(greatest(coalesce(p_limit, 25), 1), 50, v_left)
    FOR UPDATE SKIP LOCKED
  ), upd AS (
    UPDATE private.d10_expr_category_queue_v1 q SET status = 'leased', lease_until = now() + interval '5 minutes',
      attempts = q.attempts + 1
    FROM pick WHERE q.expression_id = pick.expression_id
    RETURNING q.expression_id, q.reason
  )
  SELECT coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'lemma', e.lemma, 'reason', upd.reason,
      'gloss', left(coalesce(nullif(e.raw_sources->>'definition_preview', ''), nullif(e.raw_sources->'glosses'->0->>'gloss', ''),
                             nullif(e.verification_evidence->>'definition_preview', '')), 300),
      'translations', (SELECT left(string_agg(t.translation, '; ' ORDER BY t.language_code, t.translation), 200)
                       FROM (SELECT DISTINCT t.language_code, t.translation FROM public.entity_translations t
                             WHERE t.expression_id = e.id AND t.language_code IN ('uk', 'en') LIMIT 4) t),
      -- C-1117-11: the nouns the expression is bound to (the AI says for each whether it is the semantic core)
      'nouns', (SELECT coalesce(jsonb_agg(jsonb_build_object('root_lexeme_id', n.root_lexeme_id, 'lemma', n.lemma)
                  ORDER BY n.lemma), '[]'::jsonb) FROM private.d10_expr_noun_roots_v1(e.id) n))), '[]'::jsonb)
  INTO v_items FROM upd JOIN public.expression_catalog e ON e.id = upd.expression_id;
  RETURN jsonb_build_object('ok', true, 'items', v_items, 'enabled', true, 'daily_left', v_left,
    'model', v_cfg.model, 'model_thinking', v_cfg.model_thinking, 'fallback_model', v_cfg.fallback_model,
    'fallback_thinking', v_cfg.fallback_thinking, 'batch_size', v_cfg.batch_size, 'batches_per_call', v_cfg.batches_per_call);
END $$;

-- the classifier's noun-core answers: rows {id, root_lexeme_id, core, confidence}; only real noun bindings are kept
CREATE OR REPLACE FUNCTION public.d10_expr_noun_core_record_v1(p_results jsonb, p_model text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, private AS $$
DECLARE v_n integer;
BEGIN
  INSERT INTO private.d10_expr_noun_core_v1 (expression_id, root_lexeme_id, is_core, confidence, model, decided_at)
  SELECT x.id, x.root_lexeme_id, x.core, x.confidence, p_model, now()
  FROM jsonb_to_recordset(coalesce(p_results, '[]'::jsonb)) AS x(id uuid, root_lexeme_id uuid, core boolean, confidence text)
  WHERE x.id IS NOT NULL AND x.root_lexeme_id IS NOT NULL AND x.core IS NOT NULL
    AND EXISTS (SELECT 1 FROM private.d10_expr_noun_roots_v1(x.id) n WHERE n.root_lexeme_id = x.root_lexeme_id)
  ON CONFLICT (expression_id, root_lexeme_id) DO UPDATE
    SET is_core = excluded.is_core, confidence = excluded.confidence, model = excluded.model, decided_at = now();
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN jsonb_build_object('ok', true, 'recorded', v_n);
END $$;

REVOKE ALL ON FUNCTION private.d10_expr_noun_roots_v1(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.d10_family_member_ok_v1(text, uuid, uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.d10_expr_category_lease_v2(integer, uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.d10_expr_noun_core_record_v1(jsonb, text) FROM PUBLIC;
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    EXECUTE 'REVOKE ALL ON FUNCTION public.d10_expr_category_lease_v2(integer, uuid) FROM anon, authenticated';
    EXECUTE 'REVOKE ALL ON FUNCTION public.d10_expr_noun_core_record_v1(jsonb, text) FROM anon, authenticated';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.d10_expr_category_lease_v2(integer, uuid) TO service_role';
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.d10_expr_noun_core_record_v1(jsonb, text) TO service_role';
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.d10_family_dictionary_roots_page_v3(p_job_id uuid, p_limit integer DEFAULT 2)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_roots jsonb;
  v_total integer;
  v_started timestamptz;
BEGIN
  IF p_job_id IS NULL OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 10 THEN
    RAISE EXCEPTION 'INVALID_FAMILY_DICTIONARY_REQUEST';
  END IF;
  -- C-1113-11: start of this analysis (rule D15); only journal rows written after it count as done
  SELECT j.created_at INTO v_started FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id;
  IF v_started IS NULL THEN RAISE EXCEPTION 'FAMILY_DICTIONARY_JOB_NOT_FOUND'; END IF;

  WITH verified_roots AS MATERIALIZED (
    SELECT DISTINCT l.id AS lexeme_id, l.lemma, l.pos::text AS pos,
      root_article.article_id::bigint AS article_id
    FROM public.lexeme_processing_items i
    -- C-1117-11: noun roots too (their family is filtered at injection)
    JOIN public.lexemes l ON l.id = i.lexeme_id AND l.pos IN ('verb', 'noun')
    JOIN public.lexeme_source_checks sc ON sc.item_id = i.id
      AND sc.job_id = p_job_id AND sc.source = 'Ordbokene'
      AND sc.status = 'done' AND sc.found IS TRUE
      AND sc.registered_entry IS TRUE AND sc.whole_unit_match IS TRUE
      AND sc.query_type = 'token'
    CROSS JOIN LATERAL jsonb_array_elements_text(
      CASE WHEN jsonb_typeof(sc.evidence->'raw_preview'->'article_ids') = 'array'
        THEN sc.evidence->'raw_preview'->'article_ids' ELSE '[]'::jsonb END
    ) AS root_article(article_id)
    WHERE i.job_id = p_job_id AND i.match_type = 'token'
      AND i.status = 'done' AND i.current_stage = 'semantic_audit'
      AND i.result_summary->>'promotion_status' = 'promoted'
      AND lower(btrim(i.normalized_lemma)) = lower(btrim(l.lemma))
      AND sc.evidence->'raw_preview'->>'dictionary_code' = 'bm'
      AND sc.evidence->'raw_preview'->>'pos' = l.pos
      AND lower(btrim(sc.evidence->'raw_preview'->>'canonical_lemma')) = lower(btrim(l.lemma))
      AND CASE WHEN jsonb_typeof(sc.evidence->'raw_preview'->'article_ids') = 'array'
        THEN jsonb_array_length(sc.evidence->'raw_preview'->'article_ids') = 1
          OR (jsonb_array_length(sc.evidence->'raw_preview'->'article_ids') > 1
              AND sc.evidence->'raw_preview'->>'article_selection' = 'bound_lexeme_article_set')
        ELSE false END
      AND root_article.article_id ~ '^[0-9]+$'
      -- C-1114-05 (decided 14.11): not for stage-2 items (synonyms / family 360 added in stage 2; depth 1)
      AND NOT public.d10_item_stage2_v1(i.id)
  ), flagged AS (
    SELECT r.*,
      -- C-1113-11: existing bindings no longer skip the root; done / failed count only within this analysis
      (NOT EXISTS (SELECT 1 FROM private.d10_family_dictionary_runs_v1 d
          WHERE d.root_lexeme_id = r.lexeme_id AND d.article_id = r.article_id
            AND ((d.status IN ('done', 'failed') AND d.updated_at >= v_started)
                 OR (d.status = 'retry' AND d.updated_at > now() - interval '2 minutes')))) AS need_ordbokene,
      (NOT EXISTS (SELECT 1 FROM private.d10_family_naob_runs_v1 n
          WHERE n.root_lexeme_id = r.lexeme_id
            AND ((n.status IN ('done', 'failed') AND n.updated_at >= v_started)
                 OR (n.status = 'retry' AND n.updated_at > now() - interval '2 minutes')))) AS need_naob
    FROM verified_roots r
  ), need AS (
    -- NAOB is per verb, not per article: one row per verb carries it
    SELECT f.lexeme_id, f.lemma, f.pos, f.article_id, f.need_ordbokene,
      f.need_naob AND f.article_id = min(f.article_id) OVER (PARTITION BY f.lexeme_id) AS need_naob
    FROM flagged f
  ), todo AS (
    SELECT * FROM need WHERE need_ordbokene OR need_naob
  )
  SELECT (SELECT count(*) FROM todo),
    coalesce((SELECT jsonb_agg(jsonb_build_object('lexeme_id', t.lexeme_id, 'lemma', t.lemma, 'pos', t.pos,
        'article_id', t.article_id, 'need_ordbokene', t.need_ordbokene, 'need_naob', t.need_naob)
        ORDER BY t.lemma, t.article_id)
      FROM (SELECT * FROM todo ORDER BY lemma, article_id LIMIT p_limit) t), '[]'::jsonb)
  INTO v_total, v_roots;

  RETURN jsonb_build_object('ok', true, 'roots', v_roots,
    'remaining', greatest(v_total - jsonb_array_length(v_roots), 0),
    'job_started_at', v_started);
END;
$function$;

CREATE OR REPLACE FUNCTION public.d10_inject_verified_job_family_page_v1(p_job_id uuid, p_limit integer DEFAULT 10)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_status text;
  v_candidate record;
  v_item_id uuid;
  v_claimed integer;
  v_added integer := 0;
  v_has_more boolean;
BEGIN
  IF p_job_id IS NULL OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 20 THEN
    RAISE EXCEPTION 'INVALID_FAMILY_PAGE_REQUEST';
  END IF;
  -- Serialize the ledger and job count with every retry for this job.
  SELECT j.status::text INTO v_status
  FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id FOR UPDATE;
  IF v_status IS NULL OR v_status NOT IN ('processing', 'ready', 'done', 'partial') THEN
    RAISE EXCEPTION 'FAMILY_JOB_NOT_PROCESSING';
  END IF;

  FOR v_candidate IN
    WITH verified_roots AS MATERIALIZED (
      SELECT DISTINCT i.lexeme_id AS root_lexeme_id,
        root_article.article_id::bigint AS article_id, l.pos::text AS root_pos
      FROM public.lexeme_processing_items i
      JOIN public.lexemes l ON l.id = i.lexeme_id AND l.pos IN ('verb', 'noun')  -- C-1117-11: noun roots too
      JOIN public.lexeme_source_checks sc ON sc.item_id = i.id
        AND sc.job_id = p_job_id AND sc.source = 'Ordbokene'
        AND sc.status = 'done' AND sc.found IS TRUE
        AND sc.registered_entry IS TRUE AND sc.whole_unit_match IS TRUE
        AND sc.query_type = 'token'
      -- D10 plan C (A1 follow-up): every article of the evidence is a root
      -- (one article as before, or a bound article set, see below).
      CROSS JOIN LATERAL jsonb_array_elements_text(
        CASE WHEN jsonb_typeof(sc.evidence->'raw_preview'->'article_ids') = 'array'
          THEN sc.evidence->'raw_preview'->'article_ids' ELSE '[]'::jsonb END
      ) AS root_article(article_id)
      WHERE i.job_id = p_job_id AND i.match_type = 'token'
        AND i.status = 'done' AND i.current_stage = 'semantic_audit'
        AND i.result_summary->>'promotion_status' = 'promoted'
        AND lower(btrim(i.normalized_lemma)) = lower(btrim(l.lemma))
        AND sc.evidence->'raw_preview'->>'dictionary_code' = 'bm'
        AND sc.evidence->'raw_preview'->>'pos' = l.pos
        AND lower(btrim(sc.evidence->'raw_preview'->>'canonical_lemma')) = lower(btrim(l.lemma))
        -- One article, or the bound article set of a homonym whose articles
        -- all belong to this lexeme (huske 24686 + 24687, rule R8).
        AND CASE WHEN jsonb_typeof(sc.evidence->'raw_preview'->'article_ids') = 'array'
          THEN jsonb_array_length(sc.evidence->'raw_preview'->'article_ids') = 1
            OR (jsonb_array_length(sc.evidence->'raw_preview'->'article_ids') > 1
                AND sc.evidence->'raw_preview'->>'article_selection' = 'bound_lexeme_article_set')
          ELSE false END
        AND root_article.article_id ~ '^[0-9]+$'
        -- C-1114-05 (decided 14.11): not for stage-2 items (synonyms / family 360 added in stage 2; depth 1)
        AND NOT public.d10_item_stage2_v1(i.id)
    ), candidates AS (
      SELECT DISTINCT ON (b.expression_id) b.expression_id,
        b.root_lexeme_id,
        -- NAOB binding has no Ordbøkene article: the verb's own article (ledger needs one)
        coalesce(b.source_article_id, root.article_id) AS root_article_id,
        e.lemma, e.expression_subtype
      FROM verified_roots root
      JOIN private.lexeme360_expression_roots_v1 b
        ON b.root_lexeme_id = root.root_lexeme_id
       AND ((b.source_article_id = root.article_id
             AND b.dictionary_code = 'bm'
             AND b.source_kind = 'ordbokene_parent_article')
            -- D10 07.11.2026 (D10_naob_family_v1): NAOB expressions of the verb
            OR b.source_kind = 'naob_parent_article')
      JOIN public.expression_catalog e ON e.id = b.expression_id
      WHERE nullif(btrim(e.lemma), '') IS NOT NULL
        AND private.lexeme360_subtype_is_displayable_v1(e.expression_subtype, true)
        -- C-1117-11: a noun root's expression only when it is a family member (own explanation, not a proverb,
        -- the noun is its semantic core); verb roots unchanged
        AND private.d10_family_member_ok_v1(root.root_pos, root.root_lexeme_id, e.id)
        AND NOT EXISTS (SELECT 1 FROM public.lexeme_processing_items existing
          WHERE existing.job_id = p_job_id AND existing.expression_id = e.id)
        AND NOT EXISTS (SELECT 1 FROM private.d10_job_family_injections_v1 prior
          WHERE prior.job_id = p_job_id AND prior.expression_id = e.id)
      ORDER BY b.expression_id, b.root_lexeme_id, b.source_article_id
    )
    SELECT * FROM candidates ORDER BY expression_id LIMIT p_limit
  LOOP
    INSERT INTO private.d10_job_family_injections_v1 (
      job_id, expression_id, root_lexeme_id, root_article_id
    ) VALUES (
      p_job_id, v_candidate.expression_id, v_candidate.root_lexeme_id,
      v_candidate.root_article_id
    ) ON CONFLICT (job_id, expression_id) DO NOTHING;
    GET DIAGNOSTICS v_claimed = ROW_COUNT;
    IF v_claimed = 0 THEN CONTINUE; END IF;

    INSERT INTO public.lexeme_processing_items (
      job_id, expression_id, lexeme_id, raw_input, normalized_input,
      normalized_lemma, surface_form, pos, match_type, status,
      current_stage, attempt_count, max_attempts, result_summary
    ) VALUES (
      p_job_id, v_candidate.expression_id, NULL, v_candidate.lemma,
      lower(btrim(v_candidate.lemma)), lower(btrim(v_candidate.lemma)),
      v_candidate.lemma, 'expression', 'expression', 'pending',
      'source_checks', 0, 3,
      jsonb_build_object('match_strategy', 'lexeme360_family_injection',
        'expression_subtype', v_candidate.expression_subtype,
        'root_lexeme_id', v_candidate.root_lexeme_id,
        'root_article_id', v_candidate.root_article_id,
        'identity_source', 'family_binding_v2')
    ) RETURNING id INTO v_item_id;

    UPDATE private.d10_job_family_injections_v1 SET item_id = v_item_id
    WHERE job_id = p_job_id AND expression_id = v_candidate.expression_id;

    INSERT INTO public.lexeme_source_checks (
      job_id, item_id, lexeme_id, source, stage, query, surface_form,
      query_type, status, attempt_count, max_attempts, evidence, urls,
      verification_version
    ) SELECT p_job_id, v_item_id, NULL, source_name, 'lemma',
      lower(btrim(v_candidate.lemma)), v_candidate.lemma, 'expression',
      'pending', 0, 3, '{}'::jsonb, '[]'::jsonb, 1
    FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS sources(source_name);
    v_added := v_added + 1;
  END LOOP;

  IF v_added > 0 THEN
    UPDATE public.lexeme_processing_jobs j
    SET total_items = (SELECT count(*) FROM public.lexeme_processing_items i
                       WHERE i.job_id = p_job_id), updated_at = now()
    WHERE j.id = p_job_id;
  END IF;

  SELECT EXISTS (
    SELECT 1
    FROM public.lexeme_processing_items i
    JOIN public.lexemes l ON l.id = i.lexeme_id AND l.pos IN ('verb', 'noun')  -- C-1117-11: noun roots too
    JOIN public.lexeme_source_checks sc ON sc.item_id = i.id
      AND sc.job_id = p_job_id AND sc.source = 'Ordbokene'
      AND sc.status = 'done' AND sc.found IS TRUE
      AND sc.registered_entry IS TRUE AND sc.whole_unit_match IS TRUE
      AND sc.query_type = 'token'
    JOIN private.lexeme360_expression_roots_v1 b ON b.root_lexeme_id = l.id
      AND ((b.dictionary_code = 'bm'
            AND b.source_kind = 'ordbokene_parent_article'
            AND b.source_article_id::text IN (
              SELECT jsonb_array_elements_text(sc.evidence->'raw_preview'->'article_ids')))
           -- D10 07.11.2026 (D10_naob_family_v1): NAOB expressions of the verb
           OR b.source_kind = 'naob_parent_article')
    JOIN public.expression_catalog e ON e.id = b.expression_id
    WHERE i.job_id = p_job_id AND i.match_type = 'token'
      AND i.status = 'done' AND i.current_stage = 'semantic_audit'
      AND i.result_summary->>'promotion_status' = 'promoted'
      AND lower(btrim(i.normalized_lemma)) = lower(btrim(l.lemma))
      AND sc.evidence->'raw_preview'->>'dictionary_code' = 'bm'
      AND sc.evidence->'raw_preview'->>'pos' = l.pos
      AND lower(btrim(sc.evidence->'raw_preview'->>'canonical_lemma')) = lower(btrim(l.lemma))
      AND CASE WHEN jsonb_typeof(sc.evidence->'raw_preview'->'article_ids') = 'array'
        THEN jsonb_array_length(sc.evidence->'raw_preview'->'article_ids') = 1
          OR (jsonb_array_length(sc.evidence->'raw_preview'->'article_ids') > 1
              AND sc.evidence->'raw_preview'->>'article_selection' = 'bound_lexeme_article_set')
        ELSE false END
      -- C-1114-05 (decided 14.11): not for stage-2 items (synonyms / family 360 added in stage 2; depth 1)
      AND NOT public.d10_item_stage2_v1(i.id)
      AND nullif(btrim(e.lemma), '') IS NOT NULL
        AND private.lexeme360_subtype_is_displayable_v1(e.expression_subtype, true)
      AND private.d10_family_member_ok_v1(l.pos::text, l.id, e.id)  -- C-1117-11
      AND NOT EXISTS (SELECT 1 FROM public.lexeme_processing_items existing
        WHERE existing.job_id = p_job_id AND existing.expression_id = e.id)
      AND NOT EXISTS (SELECT 1 FROM private.d10_job_family_injections_v1 prior
        WHERE prior.job_id = p_job_id AND prior.expression_id = e.id)
  ) INTO v_has_more;

  IF NOT v_has_more THEN
    INSERT INTO private.synonym_family_completed_v1(job_id) VALUES(p_job_id) ON CONFLICT(job_id) DO UPDATE SET checked_at=now();
  END IF;
  RETURN jsonb_build_object('ok', true, 'added', v_added,
    'has_more', v_has_more, 'version', 'd10_verified_family_v5');
END;
$function$;

-- the expressions already bound to nouns with an own explanation: to the classifier (category + noun core);
-- no category yet -> 'missing' (set), with a category -> 'recheck_noun' (changed only with high confidence)
INSERT INTO private.d10_expr_category_queue_v1 (expression_id, reason)
SELECT DISTINCT e.id, CASE WHEN e.category IS NULL THEN 'missing' ELSE 'recheck_noun' END
FROM public.expression_catalog e
JOIN private.lexeme360_expression_roots_v1 b ON b.expression_id = e.id
  AND b.source_kind IN ('ordbokene_parent_article', 'naob_parent_article')
JOIN public.lexemes l ON l.id = b.root_lexeme_id AND l.pos = 'noun'
WHERE nullif(btrim(e.lemma), '') IS NOT NULL
ON CONFLICT (expression_id) DO UPDATE
  SET reason = excluded.reason, status = 'pending', attempts = 0, lease_until = NULL, last_error = NULL,
      requested_at = now()
  WHERE private.d10_expr_category_queue_v1.status IN ('done', 'review', 'failed');

COMMIT;

SELECT count(*) AS noun_bound_expressions_queued FROM private.d10_expr_category_queue_v1
WHERE status = 'pending' AND reason IN ('missing', 'recheck_noun');
