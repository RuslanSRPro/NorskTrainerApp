-- C-1207-19 stage A, fixes after the review of 10.12.2026 (1097 checked statically by the user):
--  1. the first insert of an Ordbøkene article into the cache was not held: the read of a missing article returns [],
--     FOR SHARE locks only an existing row. Now writers of ordbokene_article_cache take the key of the article
--     (family ac = dictionary_code:article_id) and the publication takes it too, whether the row exists or not.
--     (Today the loader stops on a missing cached article - ORDBOKENE_EXPRESSION_SNAPSHOT_MISSING - so no publication
--     came from an empty cache read; the function no longer relies on that.)
--  2. the continuation is bound to the expression written: entity_kind = 'expression' and entity_id = p_expression_id,
--     otherwise AI_CONTINUATION_NOT_OWNER (mismatch): neither card nor continuation changes.

CREATE OR REPLACE FUNCTION private.d10_basis_trg_article_cache_v1() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
BEGIN
  IF TG_OP IN ('INSERT', 'UPDATE') THEN
    PERFORM private.d10_basis_writer_lock_v1('ac', ARRAY(SELECT r.dictionary_code || ':' || r.article_id FROM new_rows r)); END IF;
  IF TG_OP IN ('UPDATE', 'DELETE') THEN
    PERFORM private.d10_basis_writer_lock_v1('ac', ARRAY(SELECT r.dictionary_code || ':' || r.article_id FROM old_rows r)); END IF;
  RETURN NULL;
END $fn$;
DROP TRIGGER IF EXISTS zz_d10_basis_ins_v1 ON public.ordbokene_article_cache;
DROP TRIGGER IF EXISTS zz_d10_basis_upd_v1 ON public.ordbokene_article_cache;
DROP TRIGGER IF EXISTS zz_d10_basis_del_v1 ON public.ordbokene_article_cache;
CREATE TRIGGER zz_d10_basis_ins_v1 AFTER INSERT ON public.ordbokene_article_cache REFERENCING NEW TABLE AS new_rows
  FOR EACH STATEMENT EXECUTE FUNCTION private.d10_basis_trg_article_cache_v1();
CREATE TRIGGER zz_d10_basis_upd_v1 AFTER UPDATE ON public.ordbokene_article_cache REFERENCING OLD TABLE AS old_rows NEW TABLE AS new_rows
  FOR EACH STATEMENT EXECUTE FUNCTION private.d10_basis_trg_article_cache_v1();
CREATE TRIGGER zz_d10_basis_del_v1 AFTER DELETE ON public.ordbokene_article_cache REFERENCING OLD TABLE AS old_rows
  FOR EACH STATEMENT EXECUTE FUNCTION private.d10_basis_trg_article_cache_v1();

CREATE OR REPLACE FUNCTION private.d10_basis_manifest_keys_v1(p_manifest jsonb)
RETURNS bigint[] LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
  WITH e AS (SELECT x ->> 'kind' AS kind, x -> 'args' AS a FROM jsonb_array_elements(p_manifest) x),
  k(family, value) AS (
    SELECT 'sc', a ->> 'expression_id' FROM e WHERE kind = 'latest_check'
    UNION SELECT 'gl_lemma', lower(btrim(y)) FROM e, unnest(private.d10_basis_text_array_v1(a -> 'lemmas')) y WHERE kind = 'naob_glosses'
    UNION SELECT 'gl_slug', y FROM e, unnest(private.d10_basis_text_array_v1(a -> 'slugs')) y WHERE kind = 'naob_glosses'
    UNION SELECT 'gl_slug', g.naob_slug FROM e, unnest(private.d10_basis_text_array_v1(a -> 'ids')) y
          JOIN public.naob_expression_glosses g ON g.id::text = y WHERE kind = 'naob_gloss_ids'
    UNION SELECT 'syn', lower(a ->> 'lemma') FROM e WHERE kind = 'synonym_hints'
    UNION SELECT 'oc', a ->> 'article_id' FROM e WHERE kind = 'ordbokene_candidates'
    UNION SELECT 'cc', 'e:' || (a ->> 'expression_id') FROM e WHERE kind = 'card_content'
    UNION SELECT 'ac', (a ->> 'dictionary_code') || ':' || (a ->> 'article_id') FROM e WHERE kind = 'ordbokene_cache'),
  fam AS (SELECT DISTINCT family FROM k UNION
          SELECT 'gl_lemma' FROM e WHERE kind IN ('naob_glosses') UNION SELECT 'gl_slug' FROM e WHERE kind IN ('naob_glosses', 'naob_gloss_ids'))
  SELECT coalesce(array_agg(DISTINCT key ORDER BY key), '{}') FROM (
    SELECT private.d10_basis_key_v1(family, value) AS key FROM k WHERE value IS NOT NULL
    UNION SELECT private.d10_basis_key_v1(family, '*') FROM fam) z;
$fn$;

CREATE OR REPLACE FUNCTION public.d10_publish_expression_guarded_v1(p_expression_id uuid, p_variant text,
  p_translations jsonb, p_example jsonb, p_manifest jsonb, p_continuation jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
DECLARE v_key bigint; v_entry jsonb; v_old_timeout text; v_res jsonb;
  c_id uuid; c_status text; c_token uuid; c_until timestamptz; c_sha text; c_kind text; c_entity uuid;
BEGIN
  IF jsonb_typeof(p_manifest) IS DISTINCT FROM 'array' OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(p_manifest) x
      WHERE x ->> 'kind' = 'expression_row' AND x -> 'args' ->> 'id' = p_expression_id::text)
     OR EXISTS (SELECT 1 FROM jsonb_array_elements(p_manifest) x WHERE nullif(x ->> 'fp', '') IS NULL)
    THEN RAISE EXCEPTION 'AI_BASIS_MANIFEST_REQUIRED'; END IF;
  IF p_variant NOT IN ('v2', 'v3', 'v4', 'v5', 'example_v1') THEN RAISE EXCEPTION 'AI_PUBLISH_VARIANT_UNKNOWN: %', p_variant; END IF;

  -- the keys and the rows of the basis; a publication gives way to a running writer (lock_timeout < deadlock_timeout)
  v_old_timeout := current_setting('lock_timeout');
  PERFORM set_config('lock_timeout', '200ms', true);
  BEGIN
    FOREACH v_key IN ARRAY private.d10_basis_manifest_keys_v1(p_manifest) LOOP PERFORM pg_advisory_xact_lock(v_key); END LOOP;
    PERFORM 1 FROM public.expression_catalog WHERE id = p_expression_id FOR UPDATE;
    PERFORM 1 FROM public.lexemes l WHERE l.id::text IN (SELECT y FROM jsonb_array_elements(p_manifest) x,
      unnest(private.d10_basis_text_array_v1(x -> 'args' -> 'ids')) y WHERE x ->> 'kind' = 'lexeme_rows') FOR SHARE;
    PERFORM 1 FROM public.ordbokene_article_cache oc, jsonb_array_elements(p_manifest) x
      WHERE x ->> 'kind' = 'ordbokene_cache' AND oc.article_id = (x -> 'args' ->> 'article_id')::bigint
        AND oc.dictionary_code = x -> 'args' ->> 'dictionary_code' FOR SHARE OF oc;
    IF p_continuation IS NOT NULL THEN
      SELECT id, status, claim_token, claimed_until, context_sha, entity_kind, entity_id
        INTO c_id, c_status, c_token, c_until, c_sha, c_kind, c_entity
        FROM private.d10_ai_review_continuation_v1 WHERE id = (p_continuation ->> 'id')::uuid FOR UPDATE;
    END IF;
  EXCEPTION WHEN lock_not_available OR deadlock_detected THEN
    RAISE EXCEPTION 'AI_BASIS_BUSY: a writer of the basis is running - the publication gives way';
  END;
  PERFORM set_config('lock_timeout', v_old_timeout, true);

  IF p_continuation IS NOT NULL AND (c_id IS NULL OR c_status IS DISTINCT FROM 'reviewed' OR c_token IS DISTINCT FROM (p_continuation ->> 'token')::uuid
      OR c_until IS NULL OR c_until <= now() OR c_sha IS DISTINCT FROM p_continuation ->> 'context_sha') THEN
    RAISE EXCEPTION 'AI_CONTINUATION_NOT_OWNER: the continuation is not held by this call (or its basis differs)';
  END IF;
  -- the continuation must be the one of THIS expression (its own card), never another card's verdict
  IF p_continuation IS NOT NULL AND (c_kind IS DISTINCT FROM 'expression' OR c_entity IS DISTINCT FROM p_expression_id) THEN
    RAISE EXCEPTION 'AI_CONTINUATION_NOT_OWNER: the continuation belongs to another card (mismatch) - nothing written';
  END IF;

  -- the basis now = the basis the review saw (every read again, with the same function, after the locks)
  FOR v_entry IN SELECT x FROM jsonb_array_elements(p_manifest) x LOOP
    IF md5(private.d10_basis_rows_v1(v_entry ->> 'kind', v_entry -> 'args')::text) IS DISTINCT FROM v_entry ->> 'fp' THEN
      RAISE EXCEPTION 'AI_BASIS_CHANGED: % changed after the review read it', v_entry ->> 'kind';
    END IF;
  END LOOP;

  IF p_variant = 'v2' THEN v_res := to_jsonb(public.d10_publish_expression_enrichment_v2(p_expression_id, p_translations, p_example));
  ELSIF p_variant = 'v3' THEN v_res := to_jsonb(public.d10_publish_expression_enrichment_v3(p_expression_id, p_translations, p_example));
  ELSIF p_variant = 'v4' THEN v_res := to_jsonb(public.d10_publish_expression_enrichment_v4(p_expression_id, p_translations, p_example));
  ELSIF p_variant = 'v5' THEN v_res := to_jsonb(public.d10_publish_expression_enrichment_v5(p_expression_id, p_translations, p_example));
  ELSE v_res := to_jsonb(public.d10_publish_expression_example_v1(p_expression_id, p_example)); END IF;

  IF p_continuation IS NOT NULL THEN
    UPDATE private.d10_ai_review_continuation_v1
       SET status = 'closed', close_note = left(coalesce(p_continuation ->> 'note', 'written'), 500),
           claim_token = NULL, claimed_until = NULL, updated_at = now()
     WHERE id = c_id;
  END IF;
  RETURN jsonb_build_object('ok', true, 'variant', p_variant, 'result', v_res, 'continuation_closed', p_continuation IS NOT NULL);
END $fn$;

REVOKE ALL ON FUNCTION public.d10_publish_expression_guarded_v1(uuid, text, jsonb, jsonb, jsonb, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_publish_expression_guarded_v1(uuid, text, jsonb, jsonb, jsonb, jsonb) TO service_role;
REVOKE ALL ON FUNCTION private.d10_basis_manifest_keys_v1(jsonb) FROM PUBLIC, anon, authenticated;
