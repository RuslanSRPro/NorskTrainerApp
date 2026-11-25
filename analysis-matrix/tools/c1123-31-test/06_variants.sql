\pset footer off
SET session_replication_role = replica;
INSERT INTO public.lexemes(id, lemma, pos, created_at) VALUES
 ('00000000-0000-0000-0000-000000000081','[få|ha] fram','expression','2026-06-01'),
 ('00000000-0000-0000-0000-000000000082','få|ha fram','expression','2026-11-20'),
 ('00000000-0000-0000-0000-000000000083','[være|bli] skilt','expression','2026-06-01'),
 ('00000000-0000-0000-0000-000000000084','bli skilt','expression','2026-11-20');
INSERT INTO public.expression_catalog(lexeme_id, normalized_key, lemma) VALUES
 ('00000000-0000-0000-0000-000000000081','[få|ha] fram','[få|ha] fram'),
 ('00000000-0000-0000-0000-000000000083','[være|bli] skilt','[være|bli] skilt');
SET session_replication_role = origin;
\echo '--- variants dry run: only få|ha fram -> [få|ha] fram (bli skilt is a spelling of its own, not hidden by this rule)'
SELECT action, rule, hidden_lemma, main_lemma, detail FROM public.d10_card_identity_backfill_v1(true) WHERE hidden_lemma LIKE '%fram%' OR hidden_lemma LIKE '%skilt%' ORDER BY 3;
