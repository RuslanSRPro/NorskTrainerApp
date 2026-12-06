-- live definition (pg_get_functiondef), overloads: 1

-- args: p_sentence jsonb, p_release_code text
CREATE OR REPLACE FUNCTION public.build_subordinate_clause_foundation_v3(p_sentence jsonb, p_release_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare s jsonb:=p_sentence; a jsonb:=coalesce(p_sentence->'analysis','{}'::jsonb); toks jsonb; tmp jsonb;
begin
 toks:=public.sentence_model_token_projection_v2(p_sentence);
 tmp:=jsonb_build_object('version','runtime-token-projection-v1','status','interim_for_clause_foundation','tokens',toks);
 a:=jsonb_set(a,'{language_graph,sentence_model_v2}',tmp,true);
 s:=jsonb_set(s,'{analysis}',a,true);
 return (public.build_subordinate_clause_foundation_v2(s,p_release_code)||jsonb_build_object('version','subordinate-clause-foundation-v3','token_input','runtime-token-projection-v1'));
end;
$function$
