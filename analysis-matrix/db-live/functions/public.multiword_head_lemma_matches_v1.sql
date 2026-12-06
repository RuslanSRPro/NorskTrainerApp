-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb, p_token_index integer, p_expected_lemma text
CREATE OR REPLACE FUNCTION public.multiword_head_lemma_matches_v1(p_analysis jsonb, p_token_index integer, p_expected_lemma text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare v_selected text; v_match boolean:=false;
begin
 select lower(x->>'selected_lemma') into v_selected
 from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,morphology_v1}','[]'::jsonb)) x
 where nullif(x->>'token_index','')::int=p_token_index and x->>'selected_lemma' is not null limit 1;
 if v_selected=lower(p_expected_lemma) then return true; end if;
 select exists(
   select 1
   from jsonb_array_elements(coalesce(m->'surviving_readings','[]'::jsonb)) sr
   where lower(sr->>'lemma')=lower(p_expected_lemma) and sr->>'source_pos'='verb'
 ) into v_match
 from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,morphology_v1}','[]'::jsonb)) m
 where nullif(m->>'token_index','')::int=p_token_index limit 1;
 if coalesce(v_match,false) then return true; end if;
 select exists(
   select 1 from jsonb_array_elements(coalesce(t#>'{surface_resolution,candidates}','[]'::jsonb)) c
   where lower(c->>'lemma')=lower(p_expected_lemma) and c->>'source_pos'='verb'
 ) into v_match
 from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,tokens}','[]'::jsonb)) t
 where nullif(t->>'token_index','')::int=p_token_index limit 1;
 return coalesce(v_match,false);
end;
$function$
