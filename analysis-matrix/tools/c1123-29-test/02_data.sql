-- old data is loaded without triggers (it existed before the 21-23.11 guards)
SET session_replication_role = replica;
INSERT INTO public.lexemes(id, lemma, pos, created_at, verification_evidence) VALUES
 ('00000000-0000-0000-0000-000000000001','glede seg','expression','2026-05-26',NULL),
 ('00000000-0000-0000-0000-000000000002','å glede seg','expression','2026-05-29',NULL),
 ('00000000-0000-0000-0000-000000000003','i tillegg (til)','expression','2026-05-26',NULL),
 ('00000000-0000-0000-0000-000000000004','i tillegg til','expression','2026-05-30',NULL),
 ('00000000-0000-0000-0000-000000000011','dryg','adjective','2026-10-30',NULL),
 ('00000000-0000-0000-0000-000000000012','drøy','adjective','2026-11-22',NULL),
 ('00000000-0000-0000-0000-000000000013','tykk','adjective','2026-05-26',NULL),
 ('00000000-0000-0000-0000-000000000014','tjukk','adjective','2026-05-26 00:00:01',NULL),
 ('00000000-0000-0000-0000-000000000021','bry','verb','2026-11-25','{"Ordbokene":{"registered_entry":"true"}}'),
 ('00000000-0000-0000-0000-000000000022','bryr','verb','2026-07-24','{"Ordbokene":{"status":"done","registered_entry":"false"}}'),
 ('00000000-0000-0000-0000-000000000023','glede','verb','2026-06-13',NULL),
 ('00000000-0000-0000-0000-000000000024','gleder','verb','2026-06-12',NULL),
 ('00000000-0000-0000-0000-000000000031','se','verb','2026-05-26',NULL),
 ('00000000-0000-0000-0000-000000000032','sette','verb','2026-05-26',NULL),
 ('00000000-0000-0000-0000-000000000033','legge','verb','2026-05-26',NULL),
 ('00000000-0000-0000-0000-000000000034','la','verb','2026-05-26',NULL),
 ('00000000-0000-0000-0000-000000000041','lys','adjective','2026-05-26',NULL),
 ('00000000-0000-0000-0000-000000000042','lys','adverb','2026-08-12',NULL),
 ('00000000-0000-0000-0000-000000000043','kul','adjective','2026-05-26',NULL),
 ('00000000-0000-0000-0000-000000000044','kul','adverb','2026-08-12',NULL),
 ('00000000-0000-0000-0000-000000000051','fremstille','verb','2026-11-01',NULL),
 ('00000000-0000-0000-0000-000000000061','bok','noun','2026-05-26',NULL);
INSERT INTO public.lexemes(id, lemma, pos, homograph_key, created_at) VALUES
 ('00000000-0000-0000-0000-000000000062','bok','noun','II','2026-10-01');
INSERT INTO public.expression_catalog(lexeme_id, normalized_key, lemma) VALUES
 ('00000000-0000-0000-0000-000000000002','glede seg','å glede seg'),
 ('00000000-0000-0000-0000-000000000003','i tillegg (til)','i tillegg (til)');
-- forms / own articles (form table)
INSERT INTO public.lexeme_form_display_v2(lexeme_id, form_key, article_id, primary_values, alternative_values) VALUES
 ('00000000-0000-0000-0000-000000000011','pos',11057,'{dryg}','{drøy}'),
 ('00000000-0000-0000-0000-000000000012','pos',11057,'{drøy}','{dryg}'),
 ('00000000-0000-0000-0000-000000000013','pos',63198,'{tykk}','{tjukk}'),
 ('00000000-0000-0000-0000-000000000014','pos',63198,'{tjukk}','{tykk}'),
 ('00000000-0000-0000-0000-000000000021','inf',7001,'{bry}','{}'),('00000000-0000-0000-0000-000000000021','pres',7001,'{bryr}','{}'),
 ('00000000-0000-0000-0000-000000000023','inf',7002,'{glede}','{}'),('00000000-0000-0000-0000-000000000023','pres',7002,'{gleder}','{}'),
 ('00000000-0000-0000-0000-000000000031','inf',50315,'{se}','{}'),('00000000-0000-0000-0000-000000000031','ppd',50315,'{sette}','{}'),
 ('00000000-0000-0000-0000-000000000032','inf',51169,'{sette}','{}'),
 ('00000000-0000-0000-0000-000000000033','inf',7003,'{legge}','{}'),('00000000-0000-0000-0000-000000000033','pret',7003,'{la}','{}'),
 ('00000000-0000-0000-0000-000000000034','inf',7004,'{la}','{}'),
 ('00000000-0000-0000-0000-000000000041','pos',7005,'{lys}','{}'),
 ('00000000-0000-0000-0000-000000000043','pos',7006,'{kul}','{}'),
 ('00000000-0000-0000-0000-000000000051','inf',17572,'{fremstille}','{framstille}'),
 ('00000000-0000-0000-0000-000000000061','sg',8001,'{bok}','{}');
-- content: dryg / drøy equal; tykk has progress; bry no progress, bryr progress 2; glede rep 1, gleder rep 2 (same user)
INSERT INTO public.learning_progress(user_id, lexeme_id, repetitions) VALUES
 ('aaaaaaaa-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000013',3),
 ('aaaaaaaa-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000022',2),
 ('aaaaaaaa-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000023',1),
 ('aaaaaaaa-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000024',2);
INSERT INTO public.reviews(lexeme_id) VALUES ('00000000-0000-0000-0000-000000000022');
-- last analysis marks: lys adverb pos_not_confirmed, kul adverb confirmed
INSERT INTO public.lexeme_processing_items(job_id, lexeme_id, created_at, result_summary) VALUES
 ('bbbbbbbb-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000042', now(), '{"card_action":"pos_not_confirmed"}'),
 ('bbbbbbbb-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000044', now(), '{"card_action":"linked"}');
SET session_replication_role = origin;
