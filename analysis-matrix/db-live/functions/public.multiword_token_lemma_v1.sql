-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb, p_token_index integer
CREATE OR REPLACE FUNCTION public.multiword_token_lemma_v1(p_analysis jsonb, p_token_index integer)
 RETURNS text
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare v text; n int;
begin
 select count(distinct x#>>'{surface_resolution,candidates,0,lemma}'), min(x#>>'{surface_resolution,candidates,0,lemma}')
 into n,v
 from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,tokens}','[]'::jsonb)) x
 where nullif(x->>'token_index','')::int=p_token_index and x#>>'{surface_resolution,candidates,0,lemma}' is not null;
 if n=1 then return lower(v); end if;
 select lower(x->>'selected_lemma') into v from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,morphology_v1}','[]'::jsonb)) x
 where nullif(x->>'token_index','')::int=p_token_index and x->>'selected_lemma' is not null limit 1;
 return v;
end;
$function$
