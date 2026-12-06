-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme uuid
CREATE OR REPLACE FUNCTION private.d10_catalog_dictionary_entry_v1(p_lexeme uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  SELECT EXISTS (
    SELECT 1 FROM public.expression_catalog e CROSS JOIN LATERAL (SELECT to_jsonb(e) j) q
    WHERE e.lexeme_id = p_lexeme
      AND (q.j ->> 'source_ordbokene' = 'true' OR q.j ->> 'source_naob' = 'true' OR q.j ->> 'source_wiktionary' = 'true'
           OR jsonb_array_length(CASE WHEN jsonb_typeof(q.j -> 'source_urls') = 'array' THEN q.j -> 'source_urls'
                                      ELSE '[]'::jsonb END) > 0))
$function$
