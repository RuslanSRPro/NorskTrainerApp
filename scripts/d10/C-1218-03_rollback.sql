-- Rollback of 20261218110000 (C-1218-03): the inserted pieces are taken out of the four functions; the bodies must become the earlier ones.
BEGIN;
DO $p$ DECLARE r record; d text; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('private.d10_card_example_candidates_v1(uuid[])', '3b8ce8f7997d564302314a202455a0e4', $x$        -- C-1218-03 (D123): the refusal of THIS Lexin pair for THIS card translation and sense, before its entry is looked at
        WHEN e.source = 'lexin' AND e.enrichment_evidence->'card_sense_check'->>'status' = 'refused'
             AND btrim(e.enrichment_evidence->'card_sense_check'->>'card_translation') = btrim(basis.value)
             AND btrim(coalesce(e.enrichment_evidence->'card_sense_check'->>'card_sense_ref', '')) = btrim(coalesce(basis.sense_ref, ''))
             AND btrim(e.enrichment_evidence->'card_sense_check'->>'example_nb') = btrim(e.example_text)
             AND btrim(e.enrichment_evidence->'card_sense_check'->>'translation_uk') = btrim(e.translation_uk) THEN 'refused'
$x$),
    ('private.d10_canonical_examples_v2(uuid[])', 'c955d4a60107cb78e35e506afed14e68', $x$ CASE WHEN c.source = 'lexin' AND c.enrichment_evidence->'card_sense_check'->>'status' = 'accepted' AND c.enrichment_evidence->'card_sense_check' ? 'rules' AND c.enrichment_evidence->'card_sense_check'->>'card_translation' = c.basis_value THEN 0 ELSE 1 END,$x$),
    ('public.get_lexeme360_examples_v1(uuid[],uuid[])', 'a993ec25b79cad396d2343db255e30d8', $x$      CASE WHEN c.source = 'lexin' AND c.enrichment_evidence->'card_sense_check'->>'status' = 'accepted' AND c.enrichment_evidence->'card_sense_check' ? 'rules' AND c.enrichment_evidence->'card_sense_check'->>'card_translation' = c.basis_value THEN -1 ELSE 0 END +
$x$),
    ('private.d10_problem_cards_chunk_v3(uuid[])', 'b0343a52678ce147de4f57c39706bdde', $x$ AND NOT EXISTS (SELECT 1 FROM refused WHERE refused.id = q.id)$x$)) v(f, base, piece) LOOP
    d := replace(replace(pg_get_functiondef(r.f::regprocedure), E'\r', ''), replace(r.piece, E'\r', ''), '');
    IF r.f LIKE '%problem_cards_chunk_v3%' THEN
      d := replace(replace(replace(d, ' SELECT e.lexeme_id card_id, e.id, e.example_text,', ' SELECT e.lexeme_id card_id, e.example_text,'),
        ' SELECT x.lexeme_id, e.id, e.example_text,', ' SELECT x.lexeme_id, e.example_text,'), replace($x$ refused AS MATERIALIZED (
 SELECT c.id FROM private.d10_card_example_candidates_v1(ARRAY(SELECT DISTINCT coalesce(e.lexeme_id, x.lexeme_id) FROM public.entity_examples e
   LEFT JOIN public.expression_catalog x ON x.id = e.expression_id
   WHERE (e.lexeme_id IN (SELECT id FROM learning) OR e.expression_id IN (SELECT y.id FROM public.expression_catalog y WHERE y.lexeme_id IN (SELECT id FROM learning)))
     AND e.source = 'lexin' AND e.enrichment_evidence->'card_sense_check'->>'status' = 'refused')) c WHERE c.sense_class = 'refused'),
 ex AS MATERIALIZED ($x$, E'\r', ''), ' ex AS MATERIALIZED (');
    END IF;
    EXECUTE d;
    IF (SELECT md5(replace(p.prosrc, E'\r', '')) FROM pg_proc p WHERE p.oid = r.f::regprocedure) IS DISTINCT FROM r.base THEN RAISE EXCEPTION 'C1218_03_ROLLBACK %', r.f; END IF;
  END LOOP; END $p$;
COMMIT;
