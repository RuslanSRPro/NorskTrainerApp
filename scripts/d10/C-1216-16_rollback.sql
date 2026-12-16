-- rollback of C-1216-16 (20261216220000). First deploy the previous workers.
BEGIN;
DO $patch$
DECLARE r record; v text; n text;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.d10_expression_component_forms_v1(uuid[])',
     E'        AND (ll.pos=''verb'' OR (ll.lemma=ANY(string_to_array(e.normalized_key,'' '')) AND NOT private.d10_leading_verb_confirmed_v1(e.id))))   -- C-1216-16',
     E'        AND (ll.pos=''verb'' OR ll.lemma=ANY(string_to_array(e.normalized_key,'' ''))))'),
    ('private.d10_basis_manifest_keys_v1(jsonb)',
     E'FROM e WHERE kind IN (''naob_page'', ''naob_node'')',
     E'FROM e WHERE kind = ''naob_page'''),
    ('private.d10_basis_rows_v1(text,jsonb)',
     E'  ELSIF p_kind = ''naob_node'' THEN\n    -- C-1216-16: one expression node of the cached page (its explanations, examples, quotations), up to the next node\n    SELECT coalesce(jsonb_agg(jsonb_build_object(''slug'', q.k, ''node'', left(split_part(substr(q.html, q.p + 9, 60000), ''<div id="'', 1), 30000))), ''[]''::jsonb) INTO r\n    FROM (SELECT c.normalized_key AS k, c.html, position(''<div id="'' || (p_args ->> ''anchor_id'') || ''"'' IN c.html) AS p\n          FROM public.naob_article_cache c WHERE c.normalized_key = lower(btrim(p_args ->> ''slug'')) AND c.html IS NOT NULL) q\n    WHERE q.p > 0;\n  ELSIF p_kind = ''naob_search'' THEN',
     E'  ELSIF p_kind = ''naob_search'' THEN'),
    ('private.d10_basis_rows_v1(text,jsonb)',
     E'        AND (private.d10_basis_text_array_v1(p_args -> ''anchors'') IS NULL OR g.anchor_id = ANY (private.d10_basis_text_array_v1(p_args -> ''anchors'')))   -- C-1216-16\n        AND (NOT coalesce((p_args ->> ''with_link'')::boolean, false) OR g.reference_slug IS NOT NULL)',
     E'        AND (NOT coalesce((p_args ->> ''with_link'')::boolean, false) OR g.reference_slug IS NOT NULL)')) AS w(f, old, new) LOOP
    v := replace(pg_get_functiondef(r.f::regprocedure), E'\r', '');
    IF length(v) - length(replace(v, r.old, '')) <> length(r.old) THEN RAISE EXCEPTION 'C1216_16_ROLLBACK_PLACE_NOT_FOUND: %', r.f; END IF;
    EXECUTE replace(v, r.old, r.new);
  END LOOP;
  FOR r IN SELECT * FROM (VALUES
    ('private.d10_basis_rows_v1(text,jsonb)', 'c7faa6fe8b57bc519ccc780641782a7f'),
    ('private.d10_basis_manifest_keys_v1(jsonb)', '0dc4661ae2c6278345197f3e10970048'),
    ('public.d10_expression_component_forms_v1(uuid[])', 'f687d06e613b2397d11a4634d4658a97')) AS w(f, expected) LOOP
    SELECT md5(replace(p.prosrc, E'\r', '')) INTO n FROM pg_proc p WHERE p.oid = r.f::regprocedure;
    IF n IS DISTINCT FROM r.expected THEN RAISE EXCEPTION 'C1216_16_ROLLBACK_DIFFERS: % %', r.f, n; END IF;
  END LOOP;
END $patch$;
DROP FUNCTION private.d10_leading_verb_confirmed_v1(uuid);
DROP INDEX IF EXISTS public.naob_expression_glosses_anchor_idx_v1;
COMMIT;
