-- C-1218-53 (stage 1, B2 and scenarios 15-17): what the card shows when the dictionary English is of another sense.
-- L1 likefram as stored 21.12: AI uk «прямий» (sense 35156:4); Lexin en 16859 not accepted by the binding (hidden);
--    AI en «straightforward» approved together with «прямий», no sense of its own -> not shown automatically (scenario 15)
-- L2 the same, the AI en approved for the current sense (35156:4) -> shown (scenario 16)
-- L3 three Lexin entries with Ukrainian -> three shown rows, the basis is the first (scenario 17)
-- negative (review of C-1218-53, point 4), each like L2 with one difference -> the AI English stays hidden:
-- L4 the AI English names another sense (35156:9); L5 the Ukrainian changed after the approval (approved with «прямолінійний»);
-- L6 no review status (not confirmed); L7 refused (review status rejected)
-- L8 no dictionary English at all, AI English without a sense -> shown (unchanged rule)
-- L10 the English of the row differs from the approved English (approved «straightforward», the row «direct») -> hidden
-- L11 two approved pairs, today's Ukrainian is in the list but paired with another English -> hidden
-- L12 two approved pairs, this English paired with today's Ukrainian -> shown
-- L9 a SHOWN Lexin English (accepted by the binding) and a confirmed AI English -> Lexin shown, AI hidden (unchanged rule)
insert into public.lexemes(id, lemma, is_learning_lexeme) values
 ('00000000-0000-0000-0000-000000000011','likefram1',true),('00000000-0000-0000-0000-000000000012','likefram2',true),
 ('00000000-0000-0000-0000-000000000013','tre',true);
insert into public.entity_translations(id, lexeme_id, language_code, translation, source, source_entry_id, entry_order, sense_rank, translation_rank, translation_type, enrichment_evidence) values
 ('00000000-0000-0000-0011-000000000001','00000000-0000-0000-0000-000000000011','uk','прямий','ai_fallback',null,null,1,1,'primary','{"sense_ref":"35156:4","review":{"status":"accepted"}}'),
 ('00000000-0000-0000-0011-000000000002','00000000-0000-0000-0000-000000000011','en','frank','lexin',16859,0,1,1,'primary',null),
 ('00000000-0000-0000-0011-000000000003','00000000-0000-0000-0000-000000000011','en','straightforward','ai_fallback',null,null,1,1,'primary','{"review":{"status":"accepted","approved_proposal":{"answer":{"translation_ua":["прямий"],"translation_en":["straightforward"]}}}}'),
 ('00000000-0000-0000-0012-000000000001','00000000-0000-0000-0000-000000000012','uk','прямий','ai_fallback',null,null,1,1,'primary','{"sense_ref":"35156:4","review":{"status":"accepted"}}'),
 ('00000000-0000-0000-0012-000000000002','00000000-0000-0000-0000-000000000012','en','frank','lexin',16859,0,1,1,'primary',null),
 ('00000000-0000-0000-0012-000000000003','00000000-0000-0000-0000-000000000012','en','straightforward','ai_fallback',null,null,1,1,'primary','{"sense_ref":"35156:4","review":{"status":"accepted","approved_proposal":{"answer":{"translation_ua":["прямий"],"translation_en":["straightforward"]}}}}'),
 ('00000000-0000-0000-0013-000000000001','00000000-0000-0000-0000-000000000013','uk','один','lexin',1,0,1,1,'primary',null),
 ('00000000-0000-0000-0013-000000000002','00000000-0000-0000-0000-000000000013','uk','два','lexin',2,1,1,1,'primary',null),
 ('00000000-0000-0000-0013-000000000003','00000000-0000-0000-0000-000000000013','uk','три','lexin',3,2,1,1,'primary',null);
insert into private.d10_lexin_english_binding_v1(entity_id, is_expression, sense_ref, accepted) values
 ('00000000-0000-0000-0000-000000000011',false,'35156:4','{}'),('00000000-0000-0000-0000-000000000012',false,'35156:4','{}');
insert into public.lexemes(id, lemma, is_learning_lexeme) values ('00000000-0000-0000-0000-000000000014','neg14',true),('00000000-0000-0000-0000-000000000015','neg15',true),('00000000-0000-0000-0000-000000000016','neg16',true),('00000000-0000-0000-0000-000000000017','neg17',true),('00000000-0000-0000-0000-000000000018','neg18',true),('00000000-0000-0000-0000-000000000019','neg19',true);
insert into public.entity_translations(id, lexeme_id, language_code, translation, source, source_entry_id, entry_order, sense_rank, translation_rank, translation_type, enrichment_evidence) values
 ('00000000-0000-0000-0014-000000000001','00000000-0000-0000-0000-000000000014','uk','прямий','ai_fallback',null,null,1,1,'primary','{"sense_ref":"35156:4","review":{"status":"accepted"}}'),
 ('00000000-0000-0000-0014-000000000002','00000000-0000-0000-0000-000000000014','en','frank','lexin',16859,0,1,1,'primary',null),
 ('00000000-0000-0000-0014-000000000003','00000000-0000-0000-0000-000000000014','en','straightforward','ai_fallback',null,null,1,1,'primary','{"sense_ref":"35156:9","review":{"status":"accepted","approved_proposal":{"answer":{"translation_ua":["прямий"],"translation_en":["straightforward"]}}}}'),
 ('00000000-0000-0000-0015-000000000001','00000000-0000-0000-0000-000000000015','uk','прямий','ai_fallback',null,null,1,1,'primary','{"sense_ref":"35156:4","review":{"status":"accepted"}}'),
 ('00000000-0000-0000-0015-000000000002','00000000-0000-0000-0000-000000000015','en','frank','lexin',16859,0,1,1,'primary',null),
 ('00000000-0000-0000-0015-000000000003','00000000-0000-0000-0000-000000000015','en','straightforward','ai_fallback',null,null,1,1,'primary','{"sense_ref":"35156:4","review":{"status":"accepted","approved_proposal":{"answer":{"translation_ua":["прямолінійний"],"translation_en":["straightforward"]}}}}'),
 ('00000000-0000-0000-0016-000000000001','00000000-0000-0000-0000-000000000016','uk','прямий','ai_fallback',null,null,1,1,'primary','{"sense_ref":"35156:4","review":{"status":"accepted"}}'),
 ('00000000-0000-0000-0016-000000000002','00000000-0000-0000-0000-000000000016','en','frank','lexin',16859,0,1,1,'primary',null),
 ('00000000-0000-0000-0016-000000000003','00000000-0000-0000-0000-000000000016','en','straightforward','ai_fallback',null,null,1,1,'primary','{"sense_ref":"35156:4","review":{"approved_proposal":{"answer":{"translation_ua":["прямий"],"translation_en":["straightforward"]}}}}'),
 ('00000000-0000-0000-0017-000000000001','00000000-0000-0000-0000-000000000017','uk','прямий','ai_fallback',null,null,1,1,'primary','{"sense_ref":"35156:4","review":{"status":"accepted"}}'),
 ('00000000-0000-0000-0017-000000000002','00000000-0000-0000-0000-000000000017','en','frank','lexin',16859,0,1,1,'primary',null),
 ('00000000-0000-0000-0017-000000000003','00000000-0000-0000-0000-000000000017','en','straightforward','ai_fallback',null,null,1,1,'primary','{"sense_ref":"35156:4","review":{"status":"rejected","approved_proposal":{"answer":{"translation_ua":["прямий"],"translation_en":["straightforward"]}}}}'),
 ('00000000-0000-0000-0019-000000000001','00000000-0000-0000-0000-000000000019','uk','прямий','ai_fallback',null,null,1,1,'primary','{"sense_ref":"35156:4","review":{"status":"accepted"}}'),
 ('00000000-0000-0000-0019-000000000002','00000000-0000-0000-0000-000000000019','en','frank','lexin',16859,0,1,1,'primary',null),
 ('00000000-0000-0000-0019-000000000003','00000000-0000-0000-0000-000000000019','en','straightforward','ai_fallback',null,null,1,1,'primary','{"sense_ref":"35156:4","review":{"status":"accepted","approved_proposal":{"answer":{"translation_ua":["прямий"],"translation_en":["straightforward"]}}}}'),
 ('00000000-0000-0000-0018-000000000001','00000000-0000-0000-0000-000000000018','uk','прямий','ai_fallback',null,null,1,1,'primary','{"sense_ref":"35156:4","review":{"status":"accepted"}}'),
 ('00000000-0000-0000-0018-000000000003','00000000-0000-0000-0000-000000000018','en','straightforward','ai_fallback',null,null,1,1,'primary','{"review":{"status":"accepted","approved_proposal":{"answer":{"translation_ua":["прямий"],"translation_en":["straightforward"]}}}}');
insert into private.d10_lexin_english_binding_v1(entity_id, is_expression, sense_ref, accepted) values ('00000000-0000-0000-0000-000000000014',false,'35156:4','{}'),('00000000-0000-0000-0000-000000000015',false,'35156:4','{}'),('00000000-0000-0000-0000-000000000016',false,'35156:4','{}'),('00000000-0000-0000-0000-000000000017',false,'35156:4','{}'),('00000000-0000-0000-0000-000000000019',false,'35156:4','{16859}');
insert into public.lexemes(id, lemma, is_learning_lexeme) values ('00000000-0000-0000-0000-000000000020','neg20',true),('00000000-0000-0000-0000-000000000021','neg21',true),('00000000-0000-0000-0000-000000000022','pos22',true);
insert into public.entity_translations(id, lexeme_id, language_code, translation, source, source_entry_id, entry_order, sense_rank, translation_rank, translation_type, enrichment_evidence) values
 ('00000000-0000-0000-0020-000000000001','00000000-0000-0000-0000-000000000020','uk','прямий','ai_fallback',null,null,1,1,'primary','{"sense_ref":"35156:4","review":{"status":"accepted"}}'),
 ('00000000-0000-0000-0020-000000000002','00000000-0000-0000-0000-000000000020','en','frank','lexin',16859,0,1,1,'primary',null),
 ('00000000-0000-0000-0020-000000000003','00000000-0000-0000-0000-000000000020','en','direct','ai_fallback',null,null,1,1,'primary','{"sense_ref":"35156:4","review":{"status":"accepted","approved_proposal":{"answer":{"translation_ua":["прямий"],"translation_en":["straightforward"]}}}}'),
 ('00000000-0000-0000-0021-000000000001','00000000-0000-0000-0000-000000000021','uk','прямий','ai_fallback',null,null,1,1,'primary','{"sense_ref":"35156:4","review":{"status":"accepted"}}'),
 ('00000000-0000-0000-0021-000000000002','00000000-0000-0000-0000-000000000021','en','frank','lexin',16859,0,1,1,'primary',null),
 ('00000000-0000-0000-0021-000000000003','00000000-0000-0000-0000-000000000021','en','straightforward','ai_fallback',null,null,1,1,'primary','{"sense_ref":"35156:4","review":{"status":"accepted","approved_proposal":{"answer":{"translation_ua":["прямий","відвертий"],"translation_en":["frank","straightforward"]}}}}'),
 ('00000000-0000-0000-0022-000000000001','00000000-0000-0000-0000-000000000022','uk','прямий','ai_fallback',null,null,1,1,'primary','{"sense_ref":"35156:4","review":{"status":"accepted"}}'),
 ('00000000-0000-0000-0022-000000000002','00000000-0000-0000-0000-000000000022','en','frank','lexin',16859,0,1,1,'primary',null),
 ('00000000-0000-0000-0022-000000000003','00000000-0000-0000-0000-000000000022','en','straightforward','ai_fallback',null,null,1,1,'primary','{"sense_ref":"35156:4","review":{"status":"accepted","approved_proposal":{"answer":{"translation_ua":["відвертий","прямий"],"translation_en":["frank","straightforward"]}}}}');
insert into private.d10_lexin_english_binding_v1(entity_id, is_expression, sense_ref, accepted) values ('00000000-0000-0000-0000-000000000020',false,'35156:4','{}'),('00000000-0000-0000-0000-000000000021',false,'35156:4','{}'),('00000000-0000-0000-0000-000000000022',false,'35156:4','{}');
