\pset footer off
SELECT action, rule, hidden_lemma||'/'||hidden_pos hidden, main_lemma||'/'||main_pos main FROM public.d10_card_identity_backfill_v1(false) ORDER BY rule, hidden;
\echo '--- statuses'
SELECT lemma, pos, dictionary_status, is_learning_lexeme, dictionary_exclusion_reason IS NOT NULL AS has_reason,
       private.d10_canonical_card_id_v1(id) = id AS is_canonical FROM public.lexemes ORDER BY lemma, pos;
\echo '--- progress after (tykk 3, bry <- bryr 2, glede <- gleder 2 (more repetitions), gleder row gone)'
SELECT l.lemma, l.pos, p.repetitions FROM public.learning_progress p JOIN public.lexemes l ON l.id = p.lexeme_id ORDER BY 1, 2;
SELECT count(*) AS reviews_on_bry FROM public.reviews WHERE lexeme_id = '00000000-0000-0000-0000-000000000021';
SELECT count(*) AS backup_rows FROM private.d10_duplicate_policy_backup_v1;
\echo '--- second backfill run: nothing new'
SELECT count(*) AS second_run FROM public.d10_card_identity_backfill_v1(false);
