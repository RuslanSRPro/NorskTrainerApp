-- live definition (pg_get_functiondef), overloads: 1

-- args: p_token jsonb, p_release_code text, p_set_code text
CREATE OR REPLACE FUNCTION public.construction_recognition_token_matches_set_v1(p_token jsonb, p_release_code text, p_set_code text)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
with rel as (
  select metadata from public.grammar_runtime_releases where code=p_release_code
), allowed as (
  select lower(value) lemma from rel,
  jsonb_array_elements_text(coalesce(metadata#>array['construction_recognition_compiled_lexical_sets',p_set_code],'[]'::jsonb))
), token_lemmas as (
  select distinct lower(c->>'lemma') lemma
  from jsonb_array_elements(coalesce(p_token#>'{surface_resolution,candidates}','[]'::jsonb)) c
  where nullif(c->>'lemma','') is not null
)
select exists(select 1 from token_lemmas t join allowed a using(lemma));
$function$
