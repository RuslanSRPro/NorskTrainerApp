-- live definition (pg_get_functiondef), overloads: 1

-- args: p_type text, p_id uuid, p_article bigint, p_text text, p_context text
CREATE OR REPLACE FUNCTION private.synonym_sense_key_v1(p_type text, p_id uuid, p_article bigint, p_text text, p_context text)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  SELECT CASE WHEN p_type IS NULL OR p_id IS NULL OR btrim(coalesce(p_text, '')) = '' THEN NULL ELSE
    p_type || ':' || p_id::text || ':' || coalesce(
      (SELECT 'a' || p_article::text || ':' || coalesce(s.sense_path, '') || ':' || s.def_ord::text
       FROM public.d10_synonym_sense_path_v1(p_article, p_text) s WHERE p_article IS NOT NULL LIMIT 1),
      't' || md5(lower(btrim(regexp_replace(p_text, '\\s+', ' ', 'g'))) || '|' || lower(btrim(coalesce(p_context, '')))))
  END;
$function$
