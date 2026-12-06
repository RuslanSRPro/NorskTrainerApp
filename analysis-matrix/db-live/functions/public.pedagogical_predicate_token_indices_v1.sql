-- live definition (pg_get_functiondef), overloads: 1

-- args: p_model jsonb, p_predicate_id text
CREATE OR REPLACE FUNCTION public.pedagogical_predicate_token_indices_v1(p_model jsonb, p_predicate_id text)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select coalesce((
  select coalesce(p->'member_token_indices','[]'::jsonb)
  from jsonb_array_elements(coalesce(p_model#>'{syntax,predicates}','[]'::jsonb)) p
  where p->>'id'=p_predicate_id limit 1
),'[]'::jsonb);
$function$
