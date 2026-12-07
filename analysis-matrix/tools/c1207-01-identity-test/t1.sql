\set ON_ERROR_STOP 1
-- publication: verb snapshot, then noun snapshot under the same address
INSERT INTO public.naob_article_cache VALUES ('fare_2','fare','u','<html>VERB</html>','2026-11-22 10:00+00',now());
SELECT public.d10_publish_naob_glosses_v2('fare_2','2026-11-22 10:00+00', encode(sha256(convert_to('<html>VERB</html>','UTF8')),'hex'), 3,
 jsonb_build_array(jsonb_build_object('normalized_key','fare feil','naob_slug','fare_2','anchor_id','1','anchor_id_source','naob','expression_lemma','fare feil','gloss_text','ta feil','gloss_type','direct','gloss_index',1,'extractor_version',3,'source_fetched_at','2026-11-22 10:00+00','source_html_sha256',encode(sha256(convert_to('<html>VERB</html>','UTF8')),'hex'))),
 false,false,'{"headword":"fare","pos_bases":["verb"]}') AS first_publication;
UPDATE public.naob_article_cache SET html='<html>NOUN</html>', fetched_at='2026-12-07 10:42+00' WHERE normalized_key='fare_2';
SELECT public.d10_publish_naob_glosses_v2('fare_2','2026-12-07 10:42+00', encode(sha256(convert_to('<html>NOUN</html>','UTF8')),'hex'), 3,
 jsonb_build_array(jsonb_build_object('normalized_key','løpe fare for','naob_slug','fare_2','anchor_id','2','anchor_id_source','naob','expression_lemma','løpe fare for','gloss_type','reference','gloss_text','se løpe','reference_slug','løpe','reference_anchor_id','53368201','gloss_index',1,'extractor_version',3,'source_fetched_at','2026-12-07 10:42+00','source_html_sha256',encode(sha256(convert_to('<html>NOUN</html>','UTF8')),'hex'))),
 false,false,'{"headword":"fare","pos_bases":["noun"]}') AS noun_publication;
SELECT expression_lemma, stale_at IS NOT NULL AS stale, stale_reason, reference_slug, reference_anchor_id FROM public.naob_expression_glosses ORDER BY id;
-- an edited article (same headword and part of speech) supersedes nothing
UPDATE public.naob_article_cache SET html='<html>NOUN edited</html>', fetched_at='2026-12-08 10:00+00' WHERE normalized_key='fare_2';
SELECT public.d10_publish_naob_glosses_v2('fare_2','2026-12-08 10:00+00', encode(sha256(convert_to('<html>NOUN edited</html>','UTF8')),'hex'), 3,
 '[]'::jsonb, false,false,'{"headword":"fare","pos_bases":["noun"]}') AS edited_publication;
SELECT count(*) FILTER (WHERE stale_at IS NULL) AS current_rows FROM public.naob_expression_glosses;
-- legacy: no recorded identity before -> nothing superseded
INSERT INTO public.naob_article_cache VALUES ('egg_2','egg','u','<html>E2</html>','2026-12-07 10:43+00',now());
INSERT INTO public.naob_expression_glosses(normalized_key,naob_slug,anchor_id,anchor_id_source,expression_lemma,gloss_type,gloss_index,extractor_version,source_fetched_at,source_html_sha256)
VALUES ('gå som på egg','egg_2','9','naob','gå som på egg','direct',1,3,'2026-11-20','oldsha');
SELECT public.d10_publish_naob_glosses_v2('egg_2','2026-12-07 10:43+00', encode(sha256(convert_to('<html>E2</html>','UTF8')),'hex'),3,'[]'::jsonb,false,false,'{"headword":"egg","pos_bases":["noun"]}') AS legacy_publication;
SELECT expression_lemma, stale_at IS NOT NULL AS stale FROM public.naob_expression_glosses WHERE naob_slug='egg_2';
SELECT slug, identity->>'headword' h, identity->'pos_bases' p FROM private.naob_article_identity_v1 ORDER BY slug, source_fetched_at;
