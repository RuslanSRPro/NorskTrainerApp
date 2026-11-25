\pset footer off
SET session_replication_role = replica;
INSERT INTO public.lexemes(id, lemma, pos, created_at) VALUES
 ('00000000-0000-0000-0000-000000000091','[rank|rett] som et lys','expression','2026-06-01'),
 ('00000000-0000-0000-0000-000000000092','[rett|rank] som et lys','expression','2026-06-02'),
 ('00000000-0000-0000-0000-000000000093','[sette|stille] sitt lys under en skjeppe','expression','2026-06-01'),
 ('00000000-0000-0000-0000-000000000094','ikke [sette|stille] sitt lys under en skjeppe','expression','2026-06-01'),
 ('00000000-0000-0000-0000-000000000095','[i|til] rette tid','expression','2026-06-01'),
 ('00000000-0000-0000-0000-000000000096','[i|til] en viss grad','expression','2026-06-01');
INSERT INTO public.expression_catalog(lexeme_id, normalized_key, lemma) VALUES
 ('00000000-0000-0000-0000-000000000091','[rank|rett] som et lys','[rank|rett] som et lys'),
 ('00000000-0000-0000-0000-000000000092','[rett|rank] som et lys','[rett|rank] som et lys'),
 ('00000000-0000-0000-0000-000000000093','[sette|stille] sitt lys under en skjeppe','[sette|stille] sitt lys under en skjeppe'),
 ('00000000-0000-0000-0000-000000000094','ikke [sette|stille] sitt lys under en skjeppe','ikke [sette|stille] sitt lys under en skjeppe');
SET session_replication_role = origin;
\echo '--- order: only one of rank/rett som et lys; "ikke ..." and the two [i|til] entries stay'
SELECT action, rule, hidden_lemma, main_lemma, detail FROM public.d10_card_identity_backfill_v1(true)
WHERE hidden_lemma LIKE '%lys%' OR hidden_lemma LIKE '%[i|til]%' OR hidden_lemma LIKE '%skilt%' OR hidden_lemma LIKE '%fram%' ORDER BY 3;
