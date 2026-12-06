-- live definition (pg_get_functiondef), overloads: 1

-- args: p_token jsonb, p_release_code text
CREATE OR REPLACE FUNCTION public.subordinate_connector_match_v2(p_token jsonb, p_release_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare norm text; item jsonb; cls jsonb;
begin
 norm:=lower(coalesce(nullif(p_token->>'normalized',''),p_token->>'surface',''));
 if norm='' then return jsonb_build_object('matched',false); end if;
 select value into cls from jsonb_array_elements(coalesce(p_token->'lexical_classes','[]'::jsonb)) where value->>'class_code'='subjunction_connector' order by coalesce((value->>'confidence')::numeric,0) desc limit 1;
 if cls is not null then return jsonb_build_object('matched',true,'connector',norm,'effective_lexical_class','subjunction_connector','classification_source','existing_token_lexical_class','token_class',cls); end if;
 select value into item from jsonb_array_elements(public.subordinate_connector_inventory_v2(p_release_code)->'items') where value->>'connector'=norm and value->>'status'='resolved' limit 1;
 if item is not null then return jsonb_build_object('matched',true,'connector',norm,'effective_lexical_class','subjunction_connector','classification_source',item->>'classification_source','provenance',item->'provenance'); end if;
 return jsonb_build_object('matched',false,'connector',norm);
end;
$function$
