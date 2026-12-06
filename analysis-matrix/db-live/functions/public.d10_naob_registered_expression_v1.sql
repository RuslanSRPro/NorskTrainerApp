-- live definition (pg_get_functiondef), overloads: 1

-- args: p_expression_id uuid, p_query text
CREATE OR REPLACE FUNCTION public.d10_naob_registered_expression_v1(p_expression_id uuid, p_query text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  SELECT jsonb_build_object(
      'slugs', coalesce((SELECT jsonb_agg(DISTINCT s) FROM private.lexeme360_expression_roots_v1 b,
                 jsonb_array_elements_text(coalesce(b.evidence->'naob'->'slugs', '[]'::jsonb)) s
               WHERE b.expression_id = e.id), '[]'::jsonb),
      'url', to_jsonb(e.source_urls)->>0)
  FROM public.expression_catalog e
  WHERE e.id = p_expression_id
    AND e.source_naob IS TRUE
    AND lower(btrim(regexp_replace(translate(e.lemma, '[]', ''), '\\s+', ' ', 'g')))
      = lower(btrim(regexp_replace(translate(p_query, '[]', ''), '\\s+', ' ', 'g')))
    AND EXISTS (SELECT 1 FROM private.lexeme360_expression_roots_v1 b
                WHERE b.expression_id = e.id AND b.evidence ? 'naob')
$function$
