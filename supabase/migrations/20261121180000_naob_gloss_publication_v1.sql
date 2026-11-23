BEGIN;
CREATE TABLE IF NOT EXISTS private.naob_gloss_publications_v1 (
  slug text PRIMARY KEY, source_fetched_at timestamptz NOT NULL,
  source_html_sha256 text NOT NULL, extractor_version integer NOT NULL,
  row_count integer NOT NULL, completed_at timestamptz NOT NULL DEFAULT now()
);
REVOKE ALL ON private.naob_gloss_publications_v1 FROM PUBLIC, anon, authenticated;
CREATE OR REPLACE FUNCTION public.d10_publish_naob_glosses_v1(
 p_slug text, p_fetched_at timestamptz, p_sha256 text, p_version integer,
 p_rows jsonb, p_prune boolean DEFAULT false, p_empty_verified boolean DEFAULT false
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, private AS $fn$
DECLARE page public.naob_article_cache%ROWTYPE; n integer; pruned jsonb;
BEGIN
 SELECT * INTO page FROM public.naob_article_cache WHERE normalized_key=p_slug FOR UPDATE;
 IF NOT FOUND OR page.fetched_at IS DISTINCT FROM p_fetched_at
   OR encode(sha256(convert_to(page.html,'UTF8')),'hex') IS DISTINCT FROM p_sha256 THEN
   RAISE EXCEPTION 'NAOB_SNAPSHOT_CHANGED';
 END IF;
 IF jsonb_typeof(p_rows) IS DISTINCT FROM 'array' OR EXISTS (
   SELECT 1 FROM jsonb_array_elements(p_rows) r
   WHERE r->>'naob_slug' IS DISTINCT FROM p_slug
     OR (r->>'source_fetched_at')::timestamptz IS DISTINCT FROM p_fetched_at
     OR r->>'source_html_sha256' IS DISTINCT FROM p_sha256
     OR (r->>'extractor_version')::integer IS DISTINCT FROM p_version
 ) THEN RAISE EXCEPTION 'NAOB_PUBLICATION_IDENTITY_MISMATCH'; END IF;
 INSERT INTO public.naob_expression_glosses
 (normalized_key,naob_slug,anchor_id,anchor_id_source,expression_lemma,gloss_text,gloss_type,
 context_label,gloss_index,extractor_version,source_fetched_at,source_html_sha256,extracted_at)
 SELECT normalized_key,naob_slug,anchor_id,anchor_id_source,expression_lemma,gloss_text,gloss_type,
 context_label,gloss_index,extractor_version,source_fetched_at,source_html_sha256,extracted_at
 FROM jsonb_populate_recordset(NULL::public.naob_expression_glosses,p_rows)
 ON CONFLICT (normalized_key,naob_slug,anchor_id,gloss_index) DO UPDATE SET
 expression_lemma=excluded.expression_lemma,gloss_text=excluded.gloss_text,
 gloss_type=excluded.gloss_type,context_label=excluded.context_label,
 anchor_id_source=excluded.anchor_id_source,extractor_version=excluded.extractor_version,
 source_fetched_at=excluded.source_fetched_at,source_html_sha256=excluded.source_html_sha256,
 extracted_at=excluded.extracted_at;
 GET DIAGNOSTICS n=ROW_COUNT;
 IF p_prune AND (n>0 OR p_empty_verified) THEN
   IF n=0 THEN
     pruned:=public.d10_naob_glosses_prune_v2(p_slug,'[]'::jsonb,true);
   ELSE
     pruned:=public.d10_naob_glosses_prune_v1(p_slug,p_rows);
   END IF;
 END IF;
 INSERT INTO private.naob_gloss_publications_v1
 (slug,source_fetched_at,source_html_sha256,extractor_version,row_count)
 VALUES(p_slug,p_fetched_at,p_sha256,p_version,n)
 ON CONFLICT(slug) DO UPDATE SET source_fetched_at=excluded.source_fetched_at,
 source_html_sha256=excluded.source_html_sha256,extractor_version=excluded.extractor_version,
 row_count=excluded.row_count,completed_at=now();
 RETURN jsonb_build_object('upserted',n,'pruned',pruned);
END $fn$;
CREATE OR REPLACE FUNCTION public.d10_naob_gloss_publication_v1(
 p_slug text,p_fetched_at timestamptz,p_sha256 text,p_version integer
) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, private AS $fn$
 SELECT EXISTS(SELECT 1 FROM private.naob_gloss_publications_v1
 WHERE slug=p_slug AND source_fetched_at=p_fetched_at AND source_html_sha256=p_sha256
 AND extractor_version=p_version)
$fn$;
REVOKE ALL ON FUNCTION public.d10_publish_naob_glosses_v1(text,timestamptz,text,integer,jsonb,boolean,boolean) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.d10_naob_gloss_publication_v1(text,timestamptz,text,integer) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.d10_publish_naob_glosses_v1(text,timestamptz,text,integer,jsonb,boolean,boolean) TO service_role;
GRANT EXECUTE ON FUNCTION public.d10_naob_gloss_publication_v1(text,timestamptz,text,integer) TO service_role;
COMMIT;
