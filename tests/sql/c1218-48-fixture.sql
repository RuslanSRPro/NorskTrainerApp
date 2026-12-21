-- C-1218-48 (M407): cards where the basis must be the row the card shows.
-- S1 alvorlig: equal «серйозний» in the pinned main entry 70 and entry 71 (71 earlier by id) -> basis 70
-- S2 expression pinned by expression_id: entries 201/202 with equal «т», pin 202 -> basis 202 (C-1218-46/47 gave 201)
-- S3 homograph: pin 302 (hom 2); 301 is hom 1 (dropped by the display) with the same «т» as 303 (hom 2) -> basis 303 (C-1218-46/47 gave 301)
-- S4 manual: a manual row is shown first -> basis manual
-- S5 jevn: main 36219 «рівний»; earlier entries 2153 «рівномірний» and 2154 «рівний» -> shown «рівний, рівномірний» (was «рівномірний, рівний»), basis 36219
insert into public.lexemes(id, lemma, is_learning_lexeme) values
 ('00000000-0000-0000-0000-000000000001','alvorlig',true),
 ('00000000-0000-0000-0000-000000000002','uttrykk',true),
 ('00000000-0000-0000-0000-000000000003','homograf',true),
 ('00000000-0000-0000-0000-000000000004','manuell',true),
 ('00000000-0000-0000-0000-000000000005','jevn',true);
insert into public.expression_catalog(id, lexeme_id, lemma) values ('00000000-0000-0000-0000-0000000000e2','00000000-0000-0000-0000-000000000002','uttrykk');
insert into public.entity_translations(id, lexeme_id, expression_id, language_code, translation, source, source_entry_id, entry_order, sense_rank, translation_rank, translation_type, source_homograph) values
 ('00000000-0000-0000-0001-000000000002','00000000-0000-0000-0000-000000000001',null,'uk','серйозний','lexin',70,1,1,1,'primary',null),
 ('00000000-0000-0000-0001-000000000001','00000000-0000-0000-0000-000000000001',null,'uk','серйозний','lexin',71,0,1,1,'primary',null),
 ('00000000-0000-0000-0001-000000000003','00000000-0000-0000-0000-000000000001',null,'en','serious','lexin',70,1,1,1,'primary',null),
 ('00000000-0000-0000-0002-000000000002',null,'00000000-0000-0000-0000-0000000000e2','uk','т','lexin',201,0,1,1,'expression_primary',null),
 ('00000000-0000-0000-0002-000000000001',null,'00000000-0000-0000-0000-0000000000e2','uk','т','lexin',202,1,1,1,'expression_primary',null),
 ('00000000-0000-0000-0003-000000000002','00000000-0000-0000-0000-000000000003',null,'uk','т','lexin',301,0,1,1,'primary',1),
 ('00000000-0000-0000-0003-000000000003','00000000-0000-0000-0000-000000000003',null,'en','x','lexin',302,1,1,1,'primary',2),
 ('00000000-0000-0000-0003-000000000001','00000000-0000-0000-0000-000000000003',null,'uk','т','lexin',303,2,1,1,'primary',2),
 ('00000000-0000-0000-0004-000000000001','00000000-0000-0000-0000-000000000004',null,'uk','ручний','manual_verified',null,null,1,1,'primary',null),
 ('00000000-0000-0000-0004-000000000002','00000000-0000-0000-0000-000000000004',null,'uk','лексин','lexin',401,0,1,1,'primary',null),
 ('00000000-0000-0000-0005-000000000001','00000000-0000-0000-0000-000000000005',null,'uk','рівномірний','lexin',2153,0,1,1,'primary',null),
 ('00000000-0000-0000-0005-000000000002','00000000-0000-0000-0000-000000000005',null,'uk','рівний','lexin',2154,0,1,1,'primary',null),
 ('00000000-0000-0000-0005-000000000003','00000000-0000-0000-0000-000000000005',null,'uk','рівний','lexin',36219,1,1,1,'primary',null);
insert into private.d10_card_main_sense_v1(lexeme_id, expression_id, source, main_ref, homograph) values
 ('00000000-0000-0000-0000-000000000001',null,'lexin','70',null),
 (null,'00000000-0000-0000-0000-0000000000e2','lexin','202',null),
 ('00000000-0000-0000-0000-000000000003',null,'lexin','302',2),
 ('00000000-0000-0000-0000-000000000005',null,'lexin','36219',null);
