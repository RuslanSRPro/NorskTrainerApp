-- C-1207-11 (08.12.2026): a NAOB explanation row excluded by an obsolete «found elsewhere» mark.
-- Found in the control of C-1207-10 («fare feil», queries 1057): fare_1 became incompatible (part of speech differs after a
-- renumbering), the row of fare_2 was refreshed from its own current snapshot, but the mark «naob_expression_found_elsewhere:
-- fare_1» (set when the expression was found at fare_1) stayed: the upsert never touches stale_at / stale_reason. The
-- explanation was in no current source, the AI got an empty basis, refused the old translation, and the card lost it.
-- Adds a table of lifted marks and the lifting inside d10_publish_naob_glosses_v2 (same signature; the rest of the function
-- is unchanged). Existing rows heal on their next publication (no mass cleanup). Safe to run again.
SET lock_timeout = '5s'; SET statement_timeout = '60s';

CREATE TABLE IF NOT EXISTS private.d10_naob_stale_revived_v1 (
  id bigserial PRIMARY KEY,
  gloss_id text,
  naob_slug text NOT NULL,
  anchor_id text,
  expression_lemma text,
  gloss_text text,
  previous_stale_reason text NOT NULL,
  source_html_sha256 text NOT NULL,
  revived_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE private.d10_naob_stale_revived_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.d10_naob_stale_revived_v1 FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.d10_publish_naob_glosses_v2(
 p_slug text, p_fetched_at timestamptz, p_sha256 text, p_version integer,
 p_rows jsonb, p_prune boolean DEFAULT false, p_empty_verified boolean DEFAULT false,
 p_identity jsonb DEFAULT NULL
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, private AS $fn$
DECLARE page public.naob_article_cache%ROWTYPE; n integer; pruned jsonb; prev record;
  v_conflict text; v_superseded integer := 0; v_prev_sha text;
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
 IF p_identity IS NOT NULL AND jsonb_typeof(p_identity) IS DISTINCT FROM 'object' THEN
   RAISE EXCEPTION 'NAOB_ARTICLE_IDENTITY_INVALID';
 END IF;

 -- C-1207-01: the previous recorded snapshot of this address - a proven other article -> its current rows superseded
 IF p_identity IS NOT NULL THEN
   SELECT i.* INTO prev FROM private.naob_article_identity_v1 i
   WHERE i.slug = p_slug AND i.source_html_sha256 IS DISTINCT FROM p_sha256
   ORDER BY i.source_fetched_at DESC LIMIT 1;
   IF FOUND THEN
     v_prev_sha := prev.source_html_sha256;
     IF nullif(prev.identity->>'headword','') IS NOT NULL AND nullif(p_identity->>'headword','') IS NOT NULL
        AND prev.identity->>'headword' IS DISTINCT FROM p_identity->>'headword' THEN
       v_conflict := 'headword_differs';
     ELSIF jsonb_typeof(prev.identity->'pos_bases') = 'array' AND jsonb_typeof(p_identity->'pos_bases') = 'array'
        AND jsonb_array_length(prev.identity->'pos_bases') > 0 AND jsonb_array_length(p_identity->'pos_bases') > 0
        AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements_text(prev.identity->'pos_bases') a(v)
                        JOIN jsonb_array_elements_text(p_identity->'pos_bases') b(v) ON a.v = b.v) THEN
       v_conflict := 'part_of_speech_differs';
     END IF;
   END IF;
 END IF;

 INSERT INTO public.naob_expression_glosses
 (normalized_key,naob_slug,anchor_id,anchor_id_source,expression_lemma,gloss_text,gloss_type,
 context_label,gloss_index,extractor_version,source_fetched_at,source_html_sha256,extracted_at,
 reference_slug,reference_anchor_id)
 SELECT normalized_key,naob_slug,anchor_id,anchor_id_source,expression_lemma,gloss_text,gloss_type,
 context_label,gloss_index,extractor_version,source_fetched_at,source_html_sha256,extracted_at,
 reference_slug,reference_anchor_id
 FROM jsonb_populate_recordset(NULL::public.naob_expression_glosses,p_rows)
 ON CONFLICT (normalized_key,naob_slug,anchor_id,gloss_index) DO UPDATE SET
 expression_lemma=excluded.expression_lemma,gloss_text=excluded.gloss_text,
 gloss_type=excluded.gloss_type,context_label=excluded.context_label,
 anchor_id_source=excluded.anchor_id_source,extractor_version=excluded.extractor_version,
 source_fetched_at=excluded.source_fetched_at,source_html_sha256=excluded.source_html_sha256,
 extracted_at=excluded.extracted_at,
 reference_slug=excluded.reference_slug,reference_anchor_id=excluded.reference_anchor_id;
 GET DIAGNOSTICS n=ROW_COUNT;

 IF v_conflict IS NOT NULL THEN
   UPDATE public.naob_expression_glosses g
   SET stale_at = now(), stale_reason = 'naob_article_identity_incompatible:' || v_conflict
   WHERE g.naob_slug = p_slug AND g.stale_at IS NULL
     AND g.source_html_sha256 IS DISTINCT FROM p_sha256;
   GET DIAGNOSTICS v_superseded = ROW_COUNT;
 END IF;

 IF p_prune AND (n>0 OR p_empty_verified) THEN
   IF n=0 THEN
     pruned:=public.d10_naob_glosses_prune_v2(p_slug,'[]'::jsonb,true);
   ELSE
     pruned:=public.d10_naob_glosses_prune_v1(p_slug,p_rows);
   END IF;
 END IF;

 IF p_identity IS NOT NULL THEN
   INSERT INTO private.naob_article_identity_v1(slug, source_html_sha256, source_fetched_at, identity)
   VALUES (p_slug, p_sha256, p_fetched_at, p_identity)
   ON CONFLICT (slug, source_html_sha256) DO UPDATE
     SET source_fetched_at = excluded.source_fetched_at, identity = excluded.identity, recorded_at = now();
 END IF;

 -- C-1207-11: a «found elsewhere» mark (d10_naob_supersede_expression_rows_v1) is a statement about an OLDER snapshot of
 -- this address («the latest publication here no longer reproduces the expression»). A row extracted again from its OWN
 -- address, in this fresh snapshot, with its own anchor, and an article identity that did not turn into another article
 -- (v_conflict is null), makes that premise false: the mark is lifted in the same transaction as the publication, and the
 -- lifted mark is kept in private.d10_naob_stale_revived_v1. Marks of other kinds (article identity incompatible, ...)
 -- are not touched; the freshness filter of d10_naob_current_glosses_v1 is not weakened.
 IF v_conflict IS NULL THEN
   WITH fresh AS (
     SELECT f.normalized_key, f.naob_slug, f.anchor_id, f.gloss_index
     FROM jsonb_populate_recordset(NULL::public.naob_expression_glosses, p_rows) f
   ), lifted AS (
     UPDATE public.naob_expression_glosses g
     SET stale_at = NULL, stale_reason = NULL
     FROM fresh f
     WHERE g.normalized_key = f.normalized_key AND g.naob_slug = f.naob_slug AND g.anchor_id = f.anchor_id
       AND g.gloss_index = f.gloss_index
       AND g.naob_slug = p_slug AND g.source_html_sha256 = p_sha256
       AND g.stale_at IS NOT NULL AND g.stale_reason LIKE 'naob_expression_found_elsewhere:%'
     RETURNING g.id, g.naob_slug, g.anchor_id, g.expression_lemma, g.gloss_text
   )
   INSERT INTO private.d10_naob_stale_revived_v1 (gloss_id, naob_slug, anchor_id, expression_lemma, gloss_text,
     previous_stale_reason, source_html_sha256, revived_at)
   SELECT l.id::text, l.naob_slug, l.anchor_id, l.expression_lemma, l.gloss_text, 'naob_expression_found_elsewhere', p_sha256, now()
   FROM lifted l;
 END IF;

 INSERT INTO private.naob_gloss_publications_v1
 (slug,source_fetched_at,source_html_sha256,extractor_version,row_count)
 VALUES(p_slug,p_fetched_at,p_sha256,p_version,n)
 ON CONFLICT(slug) DO UPDATE SET source_fetched_at=excluded.source_fetched_at,
 source_html_sha256=excluded.source_html_sha256,extractor_version=excluded.extractor_version,
 row_count=excluded.row_count,completed_at=now();
 RETURN jsonb_build_object('upserted',n,'pruned',pruned,
   'superseded', CASE WHEN v_conflict IS NULL THEN NULL
                      ELSE jsonb_build_object('reason', v_conflict, 'rows', v_superseded,
                                              'previous_sha256', v_prev_sha) END);
END $fn$;
REVOKE ALL ON FUNCTION public.d10_publish_naob_glosses_v2(text,timestamptz,text,integer,jsonb,boolean,boolean,jsonb)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_publish_naob_glosses_v2(text,timestamptz,text,integer,jsonb,boolean,boolean,jsonb)
  TO service_role;

-- ===== the same lifting for an address whose publication is already complete =====
-- d10_publish_naob_glosses_v2 runs only while the publication of the snapshot is incomplete. After a refresh that changed
-- nothing (the same sha256) the publication stays complete, nothing is published again and the mark would stay for ever
-- («fare feil»: fare_2 held by «found elsewhere: fare_1»). The proof of the expression (lexical-worker) calls this function
-- for the page it has just read FRESH: the snapshot must still be the cached one, be the current publication of the
-- address, have no article identity conflict with the snapshot before it, and the row's own anchor must stand in the page.
CREATE OR REPLACE FUNCTION private.d10_naob_identity_conflict_v1(p_slug text, p_sha256 text)
RETURNS text LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, public, private AS $fn$
DECLARE cur record; prev record;
BEGIN
  SELECT i.* INTO cur FROM private.naob_article_identity_v1 i WHERE i.slug = p_slug AND i.source_html_sha256 = p_sha256;
  IF NOT FOUND THEN RETURN NULL; END IF;   -- no recorded identity: no proven conflict (as in the publication)
  SELECT i.* INTO prev FROM private.naob_article_identity_v1 i
  WHERE i.slug = p_slug AND i.source_html_sha256 IS DISTINCT FROM p_sha256 AND i.source_fetched_at < cur.source_fetched_at
  ORDER BY i.source_fetched_at DESC LIMIT 1;
  IF NOT FOUND THEN RETURN NULL; END IF;
  IF nullif(prev.identity->>'headword','') IS NOT NULL AND nullif(cur.identity->>'headword','') IS NOT NULL
     AND prev.identity->>'headword' IS DISTINCT FROM cur.identity->>'headword' THEN RETURN 'headword_differs'; END IF;
  IF jsonb_typeof(prev.identity->'pos_bases') = 'array' AND jsonb_typeof(cur.identity->'pos_bases') = 'array'
     AND jsonb_array_length(prev.identity->'pos_bases') > 0 AND jsonb_array_length(cur.identity->'pos_bases') > 0
     AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements_text(prev.identity->'pos_bases') a(v)
                     JOIN jsonb_array_elements_text(cur.identity->'pos_bases') b(v) ON a.v = b.v) THEN
    RETURN 'part_of_speech_differs';
  END IF;
  RETURN NULL;
END $fn$;
REVOKE ALL ON FUNCTION private.d10_naob_identity_conflict_v1(text, text) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.d10_naob_lift_found_elsewhere_v1(p_slug text, p_fetched_at timestamptz, p_sha256 text, p_forms text[])
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, private AS $fn$
DECLARE page public.naob_article_cache%ROWTYPE; n integer;
BEGIN
  IF coalesce(cardinality(p_forms), 0) = 0 OR nullif(p_slug, '') IS NULL OR nullif(p_sha256, '') IS NULL THEN
    RAISE EXCEPTION 'NAOB_LIFT_ARGUMENTS_REQUIRED';
  END IF;
  SELECT * INTO page FROM public.naob_article_cache WHERE normalized_key = p_slug;
  IF NOT FOUND OR page.fetched_at IS DISTINCT FROM p_fetched_at
     OR encode(sha256(convert_to(page.html, 'UTF8')), 'hex') IS DISTINCT FROM p_sha256 THEN
    RAISE EXCEPTION 'NAOB_SNAPSHOT_CHANGED';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM private.naob_gloss_publications_v1 p WHERE p.slug = p_slug AND p.source_html_sha256 = p_sha256) THEN
    RETURN 0;   -- not the current publication of the address: nothing is proven here
  END IF;
  IF private.d10_naob_identity_conflict_v1(p_slug, p_sha256) IS NOT NULL THEN RETURN 0; END IF;
  WITH lifted AS (
    UPDATE public.naob_expression_glosses g
    SET stale_at = NULL, stale_reason = NULL
    WHERE g.naob_slug = p_slug AND g.source_html_sha256 = p_sha256
      AND g.stale_at IS NOT NULL AND g.stale_reason LIKE 'naob_expression_found_elsewhere:%'
      AND lower(btrim(g.expression_lemma)) = ANY (SELECT lower(btrim(x)) FROM unnest(p_forms) x)
      AND g.anchor_id_source = 'naob' AND g.anchor_id IS NOT NULL AND position(g.anchor_id IN page.html) > 0
    RETURNING g.id, g.naob_slug, g.anchor_id, g.expression_lemma, g.gloss_text
  ), logged AS (
    INSERT INTO private.d10_naob_stale_revived_v1 (gloss_id, naob_slug, anchor_id, expression_lemma, gloss_text,
      previous_stale_reason, source_html_sha256, revived_at)
    SELECT l.id::text, l.naob_slug, l.anchor_id, l.expression_lemma, l.gloss_text, 'naob_expression_found_elsewhere', p_sha256, now()
    FROM lifted l RETURNING 1
  )
  SELECT count(*) INTO n FROM logged;
  RETURN n;
END $fn$;
REVOKE ALL ON FUNCTION public.d10_naob_lift_found_elsewhere_v1(text, timestamptz, text, text[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_naob_lift_found_elsewhere_v1(text, timestamptz, text, text[]) TO service_role;

-- ===== class 2: refused translations of a card in this job (memory of a semantic refusal of the TRANSLATION) =====
-- d10_ai_review_continuation_refusal_v1 finds a refusal only for exactly the same proposal (translation + example +
-- highlights). A regenerated answer with the same translation and another example passed the review again («sterk bøyning»:
-- «сильне відмінювання» refused by G7, then accepted in the generation). This lists the translations that a semantic review
-- refused for this card in this job, with the basis (context_sha) and the rules version: the caller compares the translation
-- and the senses, not the example. A refusal that rests only on the example or on its highlights is not listed.
CREATE OR REPLACE FUNCTION public.d10_ai_review_refused_translations_v1(p_job_id uuid, p_entity_id uuid, p_context_sha text,
  p_policy text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'path', c.path, 'refusal_code', c.refusal_code,
           'translation_ua', c.proposal -> 'translation_ua', 'translation_en', c.proposal -> 'translation_en',
           'sense_refs', coalesce(c.proposal -> 'sense_refs', '[]'::jsonb),
           'review_evidence', c.review_evidence) ORDER BY c.updated_at DESC), '[]'::jsonb)
  FROM private.d10_ai_review_continuation_v1 c
  WHERE c.job_id = p_job_id AND c.entity_id = p_entity_id AND c.context_sha = p_context_sha AND c.policy_version = p_policy
    AND c.refusal_code IS NOT NULL
    AND c.refusal_code = 'AI_POS_SENSE_REVIEW_REJECTED'
    AND (coalesce(c.review_evidence ->> 'reason', '') ~ 'TRANSLATION_(QUALITY|PAIR)_(FAILED|REJECTED)'
         OR coalesce(c.review_evidence #>> '{checks,translation_quality,uk}', 'true') = 'false'
         OR coalesce(c.review_evidence #>> '{checks,translation_quality,en}', 'true') = 'false'
         OR coalesce(c.review_evidence #>> '{checks,translation_quality,pair}', 'true') = 'false');
$fn$;
REVOKE ALL ON FUNCTION public.d10_ai_review_refused_translations_v1(uuid, uuid, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_ai_review_refused_translations_v1(uuid, uuid, text, text) TO service_role;
