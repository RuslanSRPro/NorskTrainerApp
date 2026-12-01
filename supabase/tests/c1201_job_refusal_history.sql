-- Existing bounded regression fixtures. No permanent writes or AI calls.
BEGIN;
SET LOCAL lock_timeout='4s';
SET LOCAL statement_timeout='20s';
DO $test$
DECLARE j uuid:='83c39f88-4c68-4256-af7b-489c2dd3c1d2';
 card uuid:='59e6a009-2bd6-48d2-84e2-47eda33e8604';
 n integer; value jsonb;
BEGIN
 SELECT count(*) INTO n FROM public.get_job_problem_items_v1(j) p WHERE p.lexeme_id=card;
 IF n<>1 THEN RAISE EXCEPTION 'REFUSAL_NOT_FOLDED: %',n; END IF;
 SELECT p.detail::jsonb INTO value FROM public.get_job_problem_items_v1(j) p WHERE p.lexeme_id=card;
 IF value#>>'{refusal,code}' IS DISTINCT FROM 'NO_OWN_MEANING_FOR_POS'
 OR jsonb_array_length(value->'missing_fields') IS DISTINCT FROM 3 THEN
 RAISE EXCEPTION 'ROOT_REASON_OR_FIELDS_LOST'; END IF;
 UPDATE private.d10_ai_review_rejections_v1
 SET job_id=gen_random_uuid(),detail='{"review":{"sense_diagnostic":{"refusal":{"code":"FUTURE_WRONG_REASON"}}}}'
 WHERE lexeme_id=card;
 SELECT p.detail::jsonb INTO value FROM public.get_job_problem_items_v1(j) p WHERE p.lexeme_id=card;
 IF value#>>'{refusal,code}' IS DISTINCT FROM 'NO_OWN_MEANING_FOR_POS' THEN
 RAISE EXCEPTION 'FUTURE_CARD_REJECTION_POLLUTED_OLD_JOB'; END IF;
 PERFORM public.d10_record_ai_review_rejection_v1(card,'AI_NO_TRANSLATION_RETURNED','{}',j);
 IF NOT EXISTS(SELECT 1 FROM private.d10_ai_review_rejections_v1 r WHERE r.lexeme_id=card AND r.job_id=j)
 THEN RAISE EXCEPTION 'REJECTION_JOB_ID_NOT_STORED'; END IF;
END $test$;
ROLLBACK;
