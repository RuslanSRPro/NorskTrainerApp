\pset footer off
\echo '--- restore: the dictionary now has its own article for bryr; a later analysis confirms lys adverb'
INSERT INTO public.lexeme_form_display_v2(lexeme_id, form_key, article_id, primary_values) VALUES ('00000000-0000-0000-0000-000000000022','inf',9999,'{bryr}');
INSERT INTO public.lexeme_processing_items(job_id, lexeme_id, created_at, result_summary) VALUES
 ('bbbbbbbb-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000042', now() + interval '1 minute', '{"card_action":"linked"}'),
 ('bbbbbbbb-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000021', now() + interval '1 minute', '{}');
SELECT public.d10_problem_cards_refresh_job_v1('bbbbbbbb-0000-0000-0000-000000000002') AS refresh_result;
SELECT lemma, pos, dictionary_status, is_learning_lexeme, private.d10_canonical_card_id_v1(id) = id AS is_canonical
FROM public.lexemes WHERE lemma IN ('bryr', 'lys') ORDER BY 1, 2;
SELECT l.lemma, k.state, k.evidence->>'restore_reason' AS restore_reason FROM private.d10_lexeme_merge_links_v1 k
JOIN public.lexemes l ON l.id = k.hidden_lexeme_id WHERE l.lemma IN ('bryr', 'lys');
\echo '--- job hook: a job creates framstille (same article as fremstille) -> hidden at the end of the job'
INSERT INTO public.lexemes(id, lemma, pos, created_at) VALUES ('00000000-0000-0000-0000-000000000052','framstille','verb','2026-11-25');
INSERT INTO public.lexeme_form_display_v2(lexeme_id, form_key, article_id, primary_values, alternative_values) VALUES
 ('00000000-0000-0000-0000-000000000052','inf',17572,'{framstille}','{fremstille}');
INSERT INTO public.lexeme_processing_items(job_id, lexeme_id, result_summary) VALUES ('bbbbbbbb-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000052','{}');
SELECT public.d10_problem_cards_refresh_job_v1('bbbbbbbb-0000-0000-0000-000000000003') ->> 'ok' AS refresh_ok;
SELECT lemma, dictionary_status FROM public.lexemes WHERE lemma IN ('framstille', 'fremstille') ORDER BY 1;
\echo '--- a failing sweep never breaks the refresh'
ALTER FUNCTION public.d10_card_identity_job_sweep_v1(uuid) RENAME TO d10_card_identity_job_sweep_v1_off;
CREATE FUNCTION public.d10_card_identity_job_sweep_v1(p uuid) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'boom'; END $$;
SELECT public.d10_problem_cards_refresh_job_v1('bbbbbbbb-0000-0000-0000-000000000003') ->> 'ok' AS refresh_ok_with_failing_sweep;
DROP FUNCTION public.d10_card_identity_job_sweep_v1(uuid);
ALTER FUNCTION public.d10_card_identity_job_sweep_v1_off(uuid) RENAME TO d10_card_identity_job_sweep_v1;
\echo '--- the existing expression guard still works: a new write of "å glede seg" goes to the existing card'
INSERT INTO public.lexemes(lemma, pos) VALUES ('Å glede seg', 'expression') ON CONFLICT DO NOTHING;
SELECT count(*) AS cards_glede_seg_identity FROM public.lexemes WHERE public.d10_expression_lemma_identity_v1(lemma) = 'glede seg';
