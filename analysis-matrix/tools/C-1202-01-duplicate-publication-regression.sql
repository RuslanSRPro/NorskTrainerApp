BEGIN; SET LOCAL statement_timeout='10s'; SET LOCAL lock_timeout='2s';
CREATE TEMP TABLE audit_results(lemma text, first_result jsonb, second_result jsonb, same_id boolean) ON COMMIT DROP;
DO $t$ DECLARE r record; item uuid; before_n bigint; result1 jsonb; result2 jsonb; target uuid;
BEGIN
SELECT id INTO item FROM public.lexeme_processing_items WHERE job_id='a6938b72-2042-457f-9da6-4529f348b7e0' AND normalized_lemma='lure på' LIMIT 1;
IF item IS NULL THEN RAISE EXCEPTION 'missing test slot'; END IF;
SELECT count(*) INTO before_n FROM public.lexemes;
FOR r IN SELECT e.id,e.lemma,e.lexeme_id FROM public.expression_catalog e JOIN public.lexemes l ON l.id=e.lexeme_id WHERE l.dictionary_status='excluded' AND l.dictionary_exclusion_reason LIKE 'd10_duplicate_of:%' LOOP
target:=public.d10_server_canonical_card_id_v1(r.lexeme_id);
UPDATE public.lexeme_processing_items SET expression_id=r.id,normalized_lemma=r.lemma,current_stage='semantic_audit',result_summary=result_summary||'{"promotion_status":"expression_promoted"}'::jsonb WHERE id=item;
UPDATE private.d10_lexeme_merge_links_v1 SET state='restored' WHERE hidden_lexeme_id=r.lexeme_id;
result1:=public.d10_publish_job_expression_cards_v1('a6938b72-2042-457f-9da6-4529f348b7e0',ARRAY[item]);
IF jsonb_array_length(result1->'unpublished_expression_ids')<>1 THEN RAISE EXCEPTION 'unproven alias accepted'; END IF;
UPDATE private.d10_lexeme_merge_links_v1 SET state='hidden' WHERE hidden_lexeme_id=r.lexeme_id;
result1:=public.d10_publish_job_expression_cards_v1('a6938b72-2042-457f-9da6-4529f348b7e0',ARRAY[item]);
result2:=public.d10_publish_job_expression_cards_v1('a6938b72-2042-457f-9da6-4529f348b7e0',ARRAY[item]);
INSERT INTO audit_results SELECT r.lemma,result1,result2,e.lexeme_id=target FROM public.expression_catalog e WHERE e.id=r.id;
END LOOP;
IF (SELECT count(*) FROM public.lexemes)<>before_n THEN RAISE EXCEPTION 'unexpected new cards'; END IF;
END $t$;
SELECT lemma,same_id,jsonb_array_length(first_result->'unpublished_expression_ids') missing_first,jsonb_array_length(second_result->'unpublished_expression_ids') missing_repeat FROM audit_results; ROLLBACK;
