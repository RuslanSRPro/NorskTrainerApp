\pset footer off
SET session_replication_role = replica;
INSERT INTO public.lexemes(id, lemma, pos, created_at) VALUES
 ('00000000-0000-0000-0000-000000000071','bryr seg om','expression','2026-07-25'),
 ('00000000-0000-0000-0000-000000000072','å bry seg om','expression','2026-05-29'),
 ('00000000-0000-0000-0000-000000000073','vær så god','expression','2026-07-07'),
 ('00000000-0000-0000-0000-000000000074','være så god','expression','2026-07-07'),
 ('00000000-0000-0000-0000-000000000075','være','verb','2026-05-26'),
 ('00000000-0000-0000-0000-000000000076','sette på','expression','2026-07-07'),
 ('00000000-0000-0000-0000-000000000077','se på','expression','2026-07-07');
INSERT INTO public.expression_catalog(lexeme_id, normalized_key, lemma) VALUES
 ('00000000-0000-0000-0000-000000000072','bry seg om','å bry seg om'),
 ('00000000-0000-0000-0000-000000000073','vær så god','vær så god'),
 ('00000000-0000-0000-0000-000000000074','være så god','være så god'),
 ('00000000-0000-0000-0000-000000000077','se på','se på');
INSERT INTO public.lexeme_form_display_v2(lexeme_id, form_key, article_id, primary_values) VALUES
 ('00000000-0000-0000-0000-000000000075','inf',7010,'{være}'),('00000000-0000-0000-0000-000000000075','imp',7010,'{vær}');
SET session_replication_role = origin;
\echo '--- R1f dry run: only bryr seg om -> å bry seg om (vær så god has its own catalog entry, sette is a verb of its own)'
SELECT action, rule, hidden_lemma, main_lemma, detail FROM public.d10_card_identity_backfill_v1(true) ORDER BY 3;
