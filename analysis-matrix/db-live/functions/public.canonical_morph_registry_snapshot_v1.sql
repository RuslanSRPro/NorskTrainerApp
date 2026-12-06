-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.canonical_morph_registry_snapshot_v1()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
  select coalesce(jsonb_agg(
    jsonb_build_object(
      'pos', r.pos,
      'form_key', r.form_key,
      'form_scope', r.form_scope,
      'canonical_features', r.canonical_features,
      'provenance_policy', r.provenance_policy,
      'source_id', 'grammar_morph_form_registry_v1:' || r.pos || ':' || r.form_key
    ) order by r.pos, r.form_key
  ), '[]'::jsonb)
  from public.grammar_morph_form_registry_v1 r
  where r.is_active;
$function$
