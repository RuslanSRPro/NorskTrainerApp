-- live definition (pg_get_functiondef), overloads: 1

-- args: p_links jsonb
CREATE OR REPLACE FUNCTION private.d10_synonym_relink_v1(p_links jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  r record;
  v_res text;
  v_links integer := 0;
  v_published integer := 0;
  v_withdrawn integer := 0;
  v_other integer := 0;
BEGIN
  IF p_links IS NULL OR jsonb_typeof(p_links) <> 'array' OR jsonb_array_length(p_links) = 0 THEN
    RETURN jsonb_build_object('links', 0);
  END IF;
  -- each link once, whatever its direction
  FOR r IN
    SELECT DISTINCT
      CASE WHEN (x->>'si') < (x->>'ti') THEN x->>'st' ELSE x->>'tt' END AS at,
      CASE WHEN (x->>'si') < (x->>'ti') THEN (x->>'si')::uuid ELSE (x->>'ti')::uuid END AS ai,
      CASE WHEN (x->>'si') < (x->>'ti') THEN x->>'tt' ELSE x->>'st' END AS bt,
      CASE WHEN (x->>'si') < (x->>'ti') THEN (x->>'ti')::uuid ELSE (x->>'si')::uuid END AS bi
    FROM jsonb_array_elements(p_links) x
    WHERE (x->>'si') IS NOT NULL AND (x->>'ti') IS NOT NULL
  LOOP
    v_links := v_links + 1;
    v_res := public.d10_synonym_publish_link_v1(r.at, r.ai, r.bt, r.bi);
    IF v_res = 'published' THEN v_published := v_published + 1;
    ELSIF v_res = 'withdrawn' THEN v_withdrawn := v_withdrawn + 1;
    ELSE v_other := v_other + 1; END IF;
    IF r.at = 'lexeme' THEN PERFORM public.sync_lexeme_synonym_column(r.ai); END IF;
    IF r.bt = 'lexeme' THEN PERFORM public.sync_lexeme_synonym_column(r.bi); END IF;
  END LOOP;
  RETURN jsonb_build_object('links', v_links, 'published', v_published, 'withdrawn', v_withdrawn, 'other', v_other);
END;
$function$
