BEGIN;
SET LOCAL lock_timeout='4s';
SET LOCAL statement_timeout='25s';
DO $test$
DECLARE j uuid:='83c39f88-4c68-4256-af7b-489c2dd3c1d2'; x uuid:='db147a8d-75cb-4fe4-881d-7504fc58147f';
  bare uuid:='3693a6b9-8bd9-4129-9584-55b05410ca26'; ids uuid[]; a jsonb; b jsonb; card uuid; n integer; before_n integer; after_n integer;
BEGIN
  SELECT array_agg(i.id) INTO ids FROM public.lexeme_processing_items i WHERE i.job_id=j AND i.expression_id=x;
  IF ids IS NULL THEN RAISE EXCEPTION 'FIXTURE_ITEM_MISSING'; END IF;
  -- Simulate an unlinked expression even after the permanent repair; the whole test rolls back.
  UPDATE public.expression_catalog SET lexeme_id=NULL WHERE id=x;
  UPDATE public.lexeme_processing_items SET lexeme_id=NULL WHERE job_id=j AND expression_id=x;
  SELECT count(*) INTO n FROM public.get_job_problem_items_v1(j) p WHERE p.lemma='først og fremst' AND p.reason='expression_card_unpublished';
  IF n<>1 THEN RAISE EXCEPTION 'MISSING_CARD_NOT_REPORTED: %',n; END IF;
  SELECT (p.detail::jsonb->>'missing_count')::integer INTO before_n FROM public.get_job_problem_items_v1(j) p WHERE p.lexeme_id=bare AND p.reason IN('example_no_translation','example_reserve');
  IF coalesce(before_n,0)<1 THEN RAISE EXCEPTION 'SECOND_EXAMPLE_NOT_REPORTED'; END IF;
  IF EXISTS(SELECT 1 FROM public.get_job_problem_items_v1(j) p WHERE p.lexeme_id=bare AND p.reason='example_no_translation') THEN
    RAISE EXCEPTION 'UNTRIED_SPARE_MARKED_AS_ERROR'; END IF;
  UPDATE public.entity_examples SET enrichment_evidence=coalesce(enrichment_evidence,'{}')||
    '{"ai_translation_rejected":{"reason":"test rejection"}}'::jsonb
    WHERE lexeme_id=bare AND example_text='jeg har bare ei krone igjen' AND language_code='nb';
  IF EXISTS(SELECT 1 FROM public.get_job_problem_items_v1(j) p WHERE p.lexeme_id=bare AND p.reason='example_no_translation')
    OR NOT EXISTS(SELECT 1 FROM public.get_job_problem_items_v1(j) p WHERE p.lexeme_id=bare AND p.reason='example_reserve') THEN
    RAISE EXCEPTION 'REJECTED_SPARE_WITH_ACCEPTED_MAIN_MARKED_AS_ERROR'; END IF;
  UPDATE public.entity_examples SET enrichment_evidence=enrichment_evidence-'ai_translation_rejected'
    WHERE lexeme_id=bare AND example_text='jeg har bare ei krone igjen' AND language_code='nb';
  UPDATE public.lexeme_processing_items SET current_stage='source_checks' WHERE id=ANY(ids);
  PERFORM public.promote_verification_results_for_job(j,1);
  IF NOT EXISTS(SELECT 1 FROM public.expression_catalog e WHERE e.id=x AND e.lexeme_id IS NOT NULL) THEN
    RAISE EXCEPTION 'PROMOTION_DID_NOT_PUBLISH_CARD'; END IF;
  a:=public.d10_publish_job_expression_cards_v1(j,ids);
  SELECT e.lexeme_id INTO card FROM public.expression_catalog e WHERE e.id=x;
  IF card IS NULL OR NOT EXISTS(SELECT 1 FROM public.lexemes l WHERE l.id=card AND l.is_learning_lexeme AND l.pos='expression') THEN
    RAISE EXCEPTION 'CARD_NOT_PUBLISHED'; END IF;
  b:=public.d10_publish_job_expression_cards_v1(j,ids);
  IF a->'cards' IS DISTINCT FROM b->'cards' OR (b->>'published_count')::integer<>0 THEN RAISE EXCEPTION 'PUBLICATION_NOT_IDEMPOTENT'; END IF;
  SELECT count(*) INTO n FROM public.lexemes l WHERE l.pos='expression' AND public.d10_expression_lemma_identity_v1(l.lemma)='først og fremst';
  IF n<>1 THEN RAISE EXCEPTION 'DUPLICATE_CARD: %',n; END IF;
  SELECT count(*) INTO n FROM public.get_canonical_lexeme_translations_v1(array[card]);
  IF n<>2 THEN RAISE EXCEPTION 'PUBLISHED_TRANSLATIONS_NOT_VISIBLE: %',n; END IF;
  IF EXISTS(SELECT 1 FROM public.get_job_problem_items_v1(j) p WHERE p.lemma='først og fremst' AND p.reason='expression_card_unpublished') THEN
    RAISE EXCEPTION 'STALE_MISSING_CARD_PROBLEM'; END IF;
  -- Cross-job pages must fail before any data is published.
  BEGIN
    PERFORM public.d10_publish_job_expression_cards_v1(gen_random_uuid(),ids);
    RAISE EXCEPTION 'FOREIGN_PAGE_ACCEPTED';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM<>'EXPRESSION_PUBLICATION_FOREIGN_ITEM' THEN RAISE; END IF;
  END;
  -- Inject a correctly tagged English row and a Lexin row of another sense, then prove neither pollutes the report.
  INSERT INTO public.entity_examples
  SELECT (jsonb_populate_record(NULL::public.entity_examples,to_jsonb(e)||jsonb_build_object(
    'id',gen_random_uuid(),'example_text','C1201 English fixture','language_code','en','translation_uk',NULL))).*
  FROM public.entity_examples e WHERE e.lexeme_id=bare LIMIT 1;
  INSERT INTO public.entity_examples
  SELECT (jsonb_populate_record(NULL::public.entity_examples,to_jsonb(e)||jsonb_build_object(
    'id',gen_random_uuid(),'example_text','C1201 annen betydning','language_code','nb','translation_uk',NULL,
    'source','lexin','source_entry_id',999999))).*
  FROM public.entity_examples e WHERE e.lexeme_id=bare LIMIT 1;
  -- The same Norwegian sentence with an accepted translation from another source is already covered.
  INSERT INTO public.entity_examples
  SELECT (jsonb_populate_record(NULL::public.entity_examples,to_jsonb(e)||jsonb_build_object(
    'id',gen_random_uuid(),'source','ordbokene','translation_uk',NULL))).*
  FROM public.entity_examples e WHERE e.lexeme_id=bare AND e.language_code='nb' AND e.translation_uk IS NOT NULL LIMIT 1;
  SELECT (p.detail::jsonb->>'missing_count')::integer INTO after_n FROM public.get_job_problem_items_v1(j) p WHERE p.lexeme_id=bare AND p.reason IN('example_no_translation','example_reserve');
  IF before_n IS DISTINCT FROM after_n THEN RAISE EXCEPTION 'FOREIGN_LANGUAGE_OR_SENSE_POLLUTED_REPORT: % %',before_n,after_n; END IF;
  UPDATE public.entity_examples SET translation_uk='У мене залишилася лише одна крона.'
    WHERE lexeme_id=bare AND example_text='jeg har bare ei krone igjen' AND language_code='nb';
  IF EXISTS(SELECT 1 FROM public.get_job_problem_items_v1(j) p WHERE p.lexeme_id=bare AND p.reason IN('example_no_translation','example_reserve')) THEN
    RAISE EXCEPTION 'TRANSLATED_SECOND_EXAMPLE_STILL_REPORTED'; END IF;
END $test$;
ROLLBACK;
SELECT 'passed: publication, idempotence, no duplicate, visible translations, report, foreign-page and language/sense isolation; all changes rolled back' result;
