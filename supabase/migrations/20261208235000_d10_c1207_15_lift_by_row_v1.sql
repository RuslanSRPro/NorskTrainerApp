-- 20261208235000_d10_c1207_15_lift_by_row_v1.sql  (C-1207-15, decided 08.12.2026)
-- Query 1074 (job 4bde3706, «fare feil»): fare_2 was published fresh (d6ec2a745ac0, 20:25), the cache equals the
-- publication, the row comes from it, its node 58063553 is native and in the page, fare_1 holds no current row of the
-- expression - and the obsolete mark «naob_expression_found_elsewhere:fare_1» stayed: C-1207-11 refused every lift at an
-- address whose PREVIOUS article differs (fare_2 was the noun on 07.12, the verb since 08.12) - exactly the renumbering
-- the lift exists for. The history of the address says nothing about a row extracted from its current snapshot.
-- Now the mark is lifted when the ROW is proven current and the duplicate the mark prevented does not exist:
--   the row comes from the current publication (its sha) and from the fresh cached snapshot (lift function), its node is
--   native (anchor_id_source naob), stands in the page and belongs to the recorded identity of THIS snapshot (its anchors),
--   and the address named by the mark holds no current row of the same expression (stale_at null, its publication's sha).
-- The same rule replaces «no conflict of the address» in d10_publish_naob_glosses_v2 (the live text is changed in place:
-- archived, each anchor checked to occur once; safe to run again). Rows are never restored by removing the mark alone.
SET lock_timeout = '5s'; SET statement_timeout = '120s';

CREATE OR REPLACE FUNCTION private.d10_naob_mark_target_clear_v1(p_normalized_key text, p_stale_reason text)
RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog, public, private AS $fn$
  -- the address named by «naob_expression_found_elsewhere:<slug>» holds no current row of the same expression
  SELECT NOT EXISTS (
    SELECT 1 FROM public.naob_expression_glosses t
    JOIN private.naob_gloss_publications_v1 tp ON tp.slug = t.naob_slug AND tp.source_html_sha256 = t.source_html_sha256
    WHERE t.naob_slug = substring(p_stale_reason FROM '^naob_expression_found_elsewhere:(.+)$')
      AND t.normalized_key = p_normalized_key AND t.stale_at IS NULL);
$fn$;
REVOKE ALL ON FUNCTION private.d10_naob_mark_target_clear_v1(text, text) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.d10_naob_lift_found_elsewhere_v1(p_slug text, p_fetched_at timestamptz, p_sha256 text, p_forms text[])
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, private AS $fn$
DECLARE page public.naob_article_cache%ROWTYPE; ident jsonb; n integer;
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
  -- C-1207-15: the recorded identity of THIS snapshot (its anchors); none recorded -> nothing is proven
  SELECT i.identity INTO ident FROM private.naob_article_identity_v1 i WHERE i.slug = p_slug AND i.source_html_sha256 = p_sha256;
  IF ident IS NULL OR jsonb_typeof(ident->'anchors') IS DISTINCT FROM 'array' THEN RETURN 0; END IF;
  WITH lifted AS (
    UPDATE public.naob_expression_glosses g
    SET stale_at = NULL, stale_reason = NULL
    WHERE g.naob_slug = p_slug AND g.source_html_sha256 = p_sha256
      AND g.stale_at IS NOT NULL AND g.stale_reason LIKE 'naob_expression_found_elsewhere:%'
      AND lower(btrim(g.expression_lemma)) = ANY (SELECT lower(btrim(x)) FROM unnest(p_forms) x)
      AND g.anchor_id_source = 'naob' AND g.anchor_id IS NOT NULL AND position('id="' || g.anchor_id || '"' IN page.html) > 0
      AND (ident->'anchors') ? g.anchor_id
      AND private.d10_naob_mark_target_clear_v1(g.normalized_key, g.stale_reason)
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

CREATE TABLE IF NOT EXISTS private.d10_function_archive_v1 (
  key text PRIMARY KEY, function_name text NOT NULL, definition text NOT NULL, archived_at timestamptz NOT NULL DEFAULT now());
REVOKE ALL ON private.d10_function_archive_v1 FROM PUBLIC, anon, authenticated;

DO $do$
DECLARE d text; sig text := 'public.d10_publish_naob_glosses_v2(text,timestamp with time zone,text,integer,jsonb,boolean,boolean,jsonb)';
  a1 text := $a$ IF v_conflict IS NULL THEN
   WITH fresh AS ($a$;
  a2 text := $a$       AND g.stale_at IS NOT NULL AND g.stale_reason LIKE 'naob_expression_found_elsewhere:%'
     RETURNING g.id, g.naob_slug, g.anchor_id, g.expression_lemma, g.gloss_text$a$;
  anc text; cnt int;
BEGIN
  d := pg_get_functiondef(sig::regprocedure);
  IF position('C-1207-15' IN d) > 0 THEN RETURN; END IF;
  FOREACH anc IN ARRAY ARRAY[a1, a2] LOOP
    cnt := (length(d) - length(replace(d, anc, ''))) / length(anc);
    IF cnt <> 1 THEN RAISE EXCEPTION 'C120715_PUBLISH_ANCHOR_NOT_UNIQUE: % (%)', left(anc, 40), cnt; END IF;
  END LOOP;
  INSERT INTO private.d10_function_archive_v1(key, function_name, definition)
  VALUES ('c1207-15:public.d10_publish_naob_glosses_v2', 'public.d10_publish_naob_glosses_v2', d) ON CONFLICT (key) DO NOTHING;
  d := replace(d, a1, $r$ -- C-1207-15: not «no conflict of the address» (a renumbered address always has one: fare_2 noun -> verb) but the
 -- row itself: its node in the identity of THIS snapshot and no current row of the expression at the address the mark names
 IF p_identity IS NOT NULL AND jsonb_typeof(p_identity->'anchors') = 'array' THEN
   WITH fresh AS ($r$);
  d := replace(d, a2, $r$       AND g.stale_at IS NOT NULL AND g.stale_reason LIKE 'naob_expression_found_elsewhere:%'
       AND g.anchor_id_source = 'naob' AND g.anchor_id IS NOT NULL AND (p_identity->'anchors') ? g.anchor_id
       AND private.d10_naob_mark_target_clear_v1(g.normalized_key, g.stale_reason)
     RETURNING g.id, g.naob_slug, g.anchor_id, g.expression_lemma, g.gloss_text$r$);
  EXECUTE d;
END $do$;

SELECT 'C-1207-15 check' AS step,
  pg_get_functiondef('public.d10_publish_naob_glosses_v2(text,timestamp with time zone,text,integer,jsonb,boolean,boolean,jsonb)'::regprocedure) LIKE '%d10_naob_mark_target_clear_v1%' AS publish_by_row,
  pg_get_functiondef('public.d10_naob_lift_found_elsewhere_v1(text,timestamp with time zone,text,text[])'::regprocedure) NOT LIKE '%d10_naob_identity_conflict_v1%' AS lift_by_row;
