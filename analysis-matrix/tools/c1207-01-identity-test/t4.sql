\set ON_ERROR_STOP 1
-- state from t1: fare_2 publication = noun sha; fare feil row (verb sha) stale by identity. Add: an old row of 'fare feil'
-- under fare_3 not reproduced by fare_3's publication, a current row of 'fare feil' under fare_9 (reproduced), and fare_1
INSERT INTO private.naob_gloss_publications_v1 VALUES ('fare_3','2026-12-07','sha3new',3,1),('fare_9','2026-12-07','sha9',3,1),('fare_1','2026-12-07','sha1',3,1);
INSERT INTO public.naob_expression_glosses(normalized_key,naob_slug,anchor_id,anchor_id_source,expression_lemma,gloss_text,gloss_type,gloss_index,extractor_version,source_fetched_at,source_html_sha256) VALUES
 ('fare feil','fare_3','30','naob','fare feil','old gloss','direct',1,3,'2026-11-01','sha3old'),
 ('fare feil','fare_9','90','naob','fare feil','other article gloss','direct',1,3,'2026-12-07','sha9'),
 ('fare feil','fare_1','10','naob','fare feil','ta feil; misforstå','direct',1,3,'2026-12-07','sha1'),
 ('gå feil','fare_3','31','naob','gå feil','other expression','direct',1,3,'2026-11-01','sha3old'),
 ('fare feil','legacy_1','40','naob','fare feil','legacy row','direct',1,3,'2026-10-01','shaL');
\echo -- current rows for generation (no superseded snapshot rows)
SELECT naob_slug, gloss_text FROM public.d10_naob_current_glosses_v1(ARRAY['Fare feil'], NULL, 'direct');
SELECT public.d10_naob_supersede_expression_rows_v1(ARRAY['fare feil','å fare feil'], 'fare_1', 'sha1') AS superseded;
SELECT naob_slug, expression_lemma, stale_at IS NOT NULL stale, stale_reason FROM public.naob_expression_glosses WHERE expression_lemma IN ('fare feil','gå feil') ORDER BY naob_slug, expression_lemma;
\echo -- not current found -> refused
SELECT public.d10_naob_supersede_expression_rows_v1(ARRAY['fare feil'], 'fare_3', 'sha3old');
