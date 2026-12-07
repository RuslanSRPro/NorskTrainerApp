\set ON_ERROR_STOP 1
-- C-1206-07 test 1: an expression item with a card but without expression_id after the CURRENT promotion.
-- V1 (dra inn shape)        : catalog row exists without a card; NAOB + Ordbokene registered entry.
-- V2 (holde seg inne shape) : no catalog row; NAOB registered entry, Ordbokene usage example (whole unit).
-- V0 (history)              : V2 with the binding step switched off = the promotion before 02.12 17:34.
-- In every variant a word card of part of speech "expression" already exists (the C-1201-11 class).
CREATE OR REPLACE FUNCTION mkcase(p_job uuid, p_lemma text, p_catalog boolean, p_ordbokene text) RETURNS uuid
LANGUAGE plpgsql AS $$
DECLARE v_item uuid; v_card uuid;
BEGIN
  INSERT INTO public.lexeme_processing_jobs(id) VALUES (p_job) ON CONFLICT DO NOTHING;
  INSERT INTO public.lexemes(lemma, pos, dictionary_status, is_learning_lexeme, verification_status)
  VALUES (p_lemma, 'expression', 'active', true, 'candidate') RETURNING id INTO v_card;
  IF p_catalog THEN
    INSERT INTO public.expression_catalog(lemma, normalized_key, verification_status)
    VALUES (p_lemma, public.normalize_expression_key(p_lemma), 'candidate');
  END IF;
  INSERT INTO public.lexeme_processing_items(job_id, normalized_lemma, surface_form, match_type, status, current_stage)
  VALUES (p_job, p_lemma, p_lemma, 'expression', 'pending', 'source_checks') RETURNING id INTO v_item;
  INSERT INTO public.lexeme_source_checks(job_id,item_id,source,status,quality,found,registered_entry,whole_unit_match,usage_match,evidence) VALUES
   (p_job,v_item,'NAOB','done','strong',true,true,true,false,'{"original_quality":"registered_entry","raw_preview":{}}'),
   (p_job,v_item,'Ordbokene','done','strong',true,p_ordbokene='reg',true,p_ordbokene='usage',
      jsonb_build_object('original_quality', CASE WHEN p_ordbokene='reg' THEN 'registered_entry' ELSE 'usage_example_match' END,
        'raw_preview', '{}'::jsonb)),
   (p_job,v_item,'Lexin','partial','not_found',false,false,false,false,'{"original_quality":"not_found"}'),
   (p_job,v_item,'Språkrådet','partial','not_found',false,false,false,false,'{"original_quality":"not_found"}'),
   (p_job,v_item,'Wiktionary','partial','not_found',false,false,false,false,'{"original_quality":"not_found"}');
  RETURN v_item;
END $$;

CREATE OR REPLACE FUNCTION outcome(p_item uuid) RETURNS TABLE(variant text, expression_id_set boolean, lexeme_id_set boolean,
  stage text, promotion text, catalog_card_is_existing_card boolean, in_expression_chains boolean) LANGUAGE sql AS $$
  SELECT i.normalized_lemma, i.expression_id IS NOT NULL, i.lexeme_id IS NOT NULL, i.current_stage,
    i.result_summary->>'promotion_status',
    EXISTS (SELECT 1 FROM public.expression_catalog e JOIN public.lexemes l ON l.id = e.lexeme_id
            WHERE e.id = i.expression_id AND l.lemma = i.normalized_lemma AND l.pos = 'expression'),
    EXISTS (SELECT 1 FROM jsonb_array_elements(public.d10_family_enrichment_items_page_v1(i.job_id, 0, 30)->'items') x
            WHERE (x->>'id')::uuid = i.id)
  FROM public.lexeme_processing_items i WHERE i.id = p_item $$;

-- V0: the history (binding step off)
BEGIN;
CREATE OR REPLACE FUNCTION public.d10_bind_orphan_expression_items_v1(p_job_id uuid, p_item_ids uuid[]) RETURNS integer
  LANGUAGE sql AS $$ SELECT 0 $$;
SELECT mkcase('00000000-0000-0000-0000-0000000000a0', 'holde seg inne', false, 'usage') AS v0 \gset
SELECT public.promote_verification_results_for_job('00000000-0000-0000-0000-0000000000a0', 10) AS promoted;
SELECT 'V0 binding off' AS run, * FROM outcome(:'v0');
ROLLBACK;

-- V1, V2: the current promotion (live binding step)
SELECT mkcase('00000000-0000-0000-0000-0000000000a1', 'dra inn', true, 'reg') AS v1 \gset
SELECT mkcase('00000000-0000-0000-0000-0000000000a2', 'holde seg inne', false, 'usage') AS v2 \gset
SELECT public.promote_verification_results_for_job('00000000-0000-0000-0000-0000000000a1', 10) AS promoted_v1;
SELECT public.promote_verification_results_for_job('00000000-0000-0000-0000-0000000000a2', 10) AS promoted_v2;
SELECT 'V1 catalog exists' AS run, * FROM outcome(:'v1')
UNION ALL SELECT 'V2 no catalog', * FROM outcome(:'v2');

-- V3 (C-1206-07 guard): the binding step does NOT bind (the two rules diverged). The expression item must be listed as
-- EXPRESSION_ROUTE_MISSING (not promoted as a word card), and a word of the same page must be promoted as before.
-- Runs only when the C-1206-07 migration is applied (promotion v15).
\if :{?skip_v3}
\else
BEGIN;
CREATE OR REPLACE FUNCTION public.d10_bind_orphan_expression_items_v1(p_job_id uuid, p_item_ids uuid[]) RETURNS integer
  LANGUAGE sql AS $$ SELECT 0 $$;
SELECT mkcase('00000000-0000-0000-0000-0000000000a3', 'holde seg inne', false, 'usage') AS v3 \gset
INSERT INTO public.lexeme_processing_items(job_id, normalized_lemma, surface_form, match_type, pos, status, current_stage)
VALUES ('00000000-0000-0000-0000-0000000000a3', 'hus', 'hus', 'token', 'noun', 'pending', 'source_checks')
RETURNING id AS w3 \gset
INSERT INTO public.lexeme_source_checks(job_id,item_id,source,status,quality,found,registered_entry,whole_unit_match,evidence)
SELECT '00000000-0000-0000-0000-0000000000a3', :'w3', s, CASE WHEN s IN ('NAOB','Ordbokene') THEN 'done' ELSE 'partial' END,
  CASE WHEN s IN ('NAOB','Ordbokene') THEN 'strong' ELSE 'not_found' END, s IN ('NAOB','Ordbokene'),
  s IN ('NAOB','Ordbokene'), s IN ('NAOB','Ordbokene'),
  CASE WHEN s IN ('NAOB','Ordbokene') THEN '{"original_quality":"registered_entry","raw_preview":{"dictionary_code":"bm","pos":"noun"}}'::jsonb
       ELSE '{"original_quality":"not_found"}'::jsonb END
FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) s;
SELECT public.promote_verification_results_for_job('00000000-0000-0000-0000-0000000000a3', 10) AS promoted_v3;
SELECT 'V3 guard: expression' AS run, i.normalized_lemma, i.expression_id IS NOT NULL AS expression_id_set,
  i.lexeme_id IS NOT NULL AS lexeme_id_set, i.current_stage, i.result_summary->>'promotion_status' AS promotion,
  i.result_summary->>'admission_reason' AS reason, i.result_summary->>'promotion_version' AS version
FROM public.lexeme_processing_items i WHERE i.id = :'v3'
UNION ALL
SELECT 'V3 guard: word of the same page', i.normalized_lemma, i.expression_id IS NOT NULL, i.lexeme_id IS NOT NULL,
  i.current_stage, i.result_summary->>'promotion_status', i.result_summary->>'admission_reason', i.result_summary->>'promotion_version'
FROM public.lexeme_processing_items i WHERE i.id = :'w3';
ROLLBACK;
\endif
