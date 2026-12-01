-- No AI calls; fixtures and their side effects are rolled back.
BEGIN;
SET LOCAL lock_timeout='4s'; SET LOCAL statement_timeout='25s';
DO $test$
DECLARE p text; card uuid; decision jsonb; n integer; detail jsonb;
 j uuid:='83c39f88-4c68-4256-af7b-489c2dd3c1d2';
 bare uuid:='3693a6b9-8bd9-4129-9584-55b05410ca26';
BEGIN
 FOREACH p IN ARRAY ARRAY['subjunction','conjunction','preposition','determiner','pronoun','numeral'] LOOP
   decision:=public.d10_admission_decision_v1('{}','zzreferencepolicytest',NULL,p,'token',NULL);
   IF decision->>'admit' IS DISTINCT FROM 'true' OR decision->>'function_word_reference' IS DISTINCT FROM 'true' THEN
     RAISE EXCEPTION 'REFERENCE_ADMISSION_FAILED: % %',p,decision; END IF;
   INSERT INTO public.lexemes(lemma,pos) VALUES('zzreferencepolicytest',p) RETURNING id INTO card;
   IF NOT EXISTS(SELECT 1 FROM public.lexemes WHERE id=card AND NOT is_learning_lexeme
     AND dictionary_status='active' AND dictionary_exclusion_reason='function_word_pos_reference') THEN
     RAISE EXCEPTION 'REFERENCE_MARK_FAILED: %',p; END IF;
   UPDATE public.lexemes SET is_learning_lexeme=true,dictionary_exclusion_reason=NULL WHERE id=card;
   IF EXISTS(SELECT 1 FROM public.lexemes WHERE id=card AND is_learning_lexeme) THEN
     RAISE EXCEPTION 'REFERENCE_MARK_OVERWRITTEN: %',p; END IF;
 END LOOP;
 FOREACH p IN ARRAY ARRAY['noun','verb','adjective','adverb','expression','proper_noun','interjection'] LOOP
   IF public.d10_is_reference_pos_v1(p) THEN RAISE EXCEPTION 'ORDINARY_POS_RECLASSIFIED: %',p; END IF;
   INSERT INTO public.lexemes(lemma,pos) VALUES('zzreferencepolicytest',p) RETURNING id INTO card;
   IF NOT EXISTS(SELECT 1 FROM public.lexemes WHERE id=card AND is_learning_lexeme) THEN
     RAISE EXCEPTION 'ORDINARY_CARD_EXCLUDED: %',p; END IF;
 END LOOP;
 IF public.d10_is_reference_pos_v1('adverb') OR public.d10_is_reference_pos_v1('verbalsubstantiv')
 OR NOT public.d10_is_reference_pos_v1('Subjunksjon') OR NOT public.d10_is_reference_pos_v1('pronoun_personal') THEN
   RAISE EXCEPTION 'POS_NORMALIZATION_FAILED'; END IF;
 decision:=public.d10_admission_decision_v1('{}','i',NULL,'preposition','token',NULL);
 IF decision->>'admit' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'ONE_LETTER_REFERENCE_BLOCKED: %',decision; END IF;
 decision:=public.d10_admission_decision_v1('{"NAOB":{"found":true,"registered_entry":true,"evidence":{"pos_match":"mismatch","requested_pos":"subjunction"}}}',
   'zzreferencepolicytest',NULL,'subjunction','token',NULL);
 IF decision->>'reason' IS DISTINCT FROM 'CONFIRMED_ARTICLE_POS_CONFLICT' THEN
   RAISE EXCEPTION 'SOURCE_CONFLICT_GUARD_BYPASSED'; END IF;
 -- Same lemma, separate ordinary and reference cards: no R8/R9 merge or content copy.
 SELECT count(*) INTO n FROM public.lexemes WHERE lemma='zzreferencepolicytest';
 IF n<>13 THEN RAISE EXCEPTION 'POS_CARD_IDENTITIES_CHANGED: %',n; END IF;
 -- An attempted spare and an untouched spare are equally informational once the main pair is accepted.
 UPDATE public.entity_examples SET enrichment_evidence=coalesce(enrichment_evidence,'{}')||
   '{"ai_translation_rejected":{"reason":"test rejection"}}'::jsonb
 WHERE lexeme_id=bare AND example_text='jeg har bare ei krone igjen' AND language_code='nb';
 IF EXISTS(SELECT 1 FROM public.get_job_problem_items_v1(j) p WHERE p.lexeme_id=bare AND p.reason='example_no_translation') THEN
   RAISE EXCEPTION 'REJECTED_SPARE_BLOCKS_COMPLETE_CARD'; END IF;
 SELECT p.detail::jsonb INTO detail FROM public.get_job_problem_items_v1(j) p WHERE p.lexeme_id=bare AND p.reason='example_reserve';
 IF detail->>'status' IS DISTINCT FROM 'not_needed_primary_accepted'
 OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(detail->'examples') e WHERE e->'rejection'->>'reason'='test rejection') THEN
   RAISE EXCEPTION 'SPARE_DIAGNOSTIC_LOST'; END IF;
 -- Without an accepted main pair it must still be actionable.
 UPDATE public.entity_examples SET translation_uk=NULL WHERE lexeme_id=bare AND language_code='nb';
 IF NOT EXISTS(SELECT 1 FROM public.get_job_problem_items_v1(j) p WHERE p.lexeme_id=bare AND p.reason='example_no_translation') THEN
   RAISE EXCEPTION 'MISSING_MAIN_EXAMPLE_HIDDEN'; END IF;
END $test$;
ROLLBACK;
