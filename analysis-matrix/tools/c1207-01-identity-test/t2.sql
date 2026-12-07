\set ON_ERROR_STOP 1
INSERT INTO public.lexemes(id,lemma,pos) VALUES ('00000000-0000-0000-0000-00000000000a','x','noun'),('00000000-0000-0000-0000-00000000000b','x','noun'),('00000000-0000-0000-0000-00000000000c','x','noun');
INSERT INTO private.d10_naob_homograph_cards_v1(main_lexeme_id,slug,decision,hgno,card_lexeme_id,definition) VALUES
 ('00000000-0000-0000-0000-00000000000a','x_2','main_article',2,'00000000-0000-0000-0000-00000000000a','main meaning'),
 ('00000000-0000-0000-0000-00000000000a','x_3','r9_card',3,'00000000-0000-0000-0000-00000000000b','second meaning'),
 ('00000000-0000-0000-0000-00000000000a','x_5','r8_same_forms',5,'00000000-0000-0000-0000-00000000000c','r8 meaning');
INSERT INTO private.d10_lexeme_merge_links_v1(hidden_lexeme_id,visible_lexeme_id,reason,evidence,state) VALUES
 ('00000000-0000-0000-0000-00000000000c','00000000-0000-0000-0000-00000000000a','naob_r8_same_forms_as_main','{"slug":"x_5"}','hidden');
\echo -- target taken by a decision that stays
SELECT public.d10_rebind_naob_homographs_v1('00000000-0000-0000-0000-00000000000a','[{"old_slug":"x_2","new_slug":"x_3"}]',NULL);
\echo -- swap x_2 <-> x_3 and move x_5 -> x_6, one call
SELECT public.d10_rebind_naob_homographs_v1('00000000-0000-0000-0000-00000000000a',
 '[{"old_slug":"x_2","new_slug":"x_3","hgno":3,"definition":"main meaning edited","evidence":{"identity":{"headword":"x"}}},{"old_slug":"x_3","new_slug":"x_2","hgno":2},{"old_slug":"x_5","new_slug":"x_6","hgno":6}]',NULL);
SELECT slug, decision, hgno, card_lexeme_id, definition, evidence->'rebound_from'->>'slug' AS from_slug FROM private.d10_naob_homograph_cards_v1 ORDER BY slug;
SELECT event, slug, incoming->>'slug' AS to_slug FROM private.d10_naob_homograph_history_v2 ORDER BY id;
SELECT evidence FROM private.d10_lexeme_merge_links_v1;
\echo -- the same call again (a second division)
SELECT public.d10_rebind_naob_homographs_v1('00000000-0000-0000-0000-00000000000a',
 '[{"old_slug":"x_2","new_slug":"x_3"},{"old_slug":"x_3","new_slug":"x_2"},{"old_slug":"x_5","new_slug":"x_6"}]',NULL);
SELECT count(*) AS history_rows FROM private.d10_naob_homograph_history_v2;
\echo -- recheck open / close
SELECT public.d10_record_naob_identity_recheck_v1('00000000-0000-0000-0000-00000000000a','r9_decision','x_2','identity_undetermined','{"a":1}',NULL);
SELECT public.d10_record_naob_identity_recheck_v1('00000000-0000-0000-0000-00000000000a','r9_decision','x_9','identity_incompatible','{}',NULL);
SELECT public.d10_close_naob_identity_recheck_v1('00000000-0000-0000-0000-00000000000a','r9_decision','x_2','{}') AS closed_one;
SELECT slug, closed_at IS NOT NULL AS closed FROM private.d10_naob_identity_recheck_v1 ORDER BY slug;
