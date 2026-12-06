-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.subordinate_connector_inventory_v2(p_release_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare items jsonb:='[]'::jsonb; r record; prov jsonb; v_release_id uuid;
begin
 select id into v_release_id from public.grammar_runtime_releases where code=p_release_code;
 if v_release_id is null then raise exception 'Runtime release % not found',p_release_code; end if;
 for r in select distinct m.normalized_lemma connector from public.grammar_lexical_class_members m join public.grammar_lexical_classes c on c.id=m.class_id where c.code='subjunction_connector' and c.is_active and m.is_active and m.normalized_lemma is not null order by m.normalized_lemma loop
   select coalesce(jsonb_agg(jsonb_build_object('source_type','lexical_class_member','member_id',m.id,'class_id',c.id,'source',m.source,'pos',m.pos,'confidence',m.confidence,'evidence',m.evidence) order by m.id),'[]'::jsonb) into prov
   from public.grammar_lexical_class_members m join public.grammar_lexical_classes c on c.id=m.class_id where c.code='subjunction_connector' and c.is_active and m.is_active and m.normalized_lemma=r.connector;
   items:=items||jsonb_build_array(jsonb_build_object('connector',r.connector,'status','resolved','effective_lexical_class','subjunction_connector','classification_source','existing_lexical_class','provenance',prov));
 end loop;
 for r in select normalized_surface connector,provenance,payload,pos from public.grammar_runtime_lexical_overlays_v1 where release_id=v_release_id and overlay_type='lexical_class_overlay' and lexical_class_code='subjunction_connector' and is_enabled order by normalized_surface loop
   if not exists(select 1 from jsonb_array_elements(items) i where i->>'connector'=r.connector) then
     items:=items||jsonb_build_array(jsonb_build_object('connector',r.connector,'status','resolved','effective_lexical_class','subjunction_connector','classification_source','runtime_materialized_source_overlay','provenance',r.provenance,'payload',r.payload,'pos',r.pos));
   end if;
 end loop;
 return jsonb_build_object('version','subordinate-connector-inventory-v2','status','ready','release_code',p_release_code,'items',items,'summary',jsonb_build_object('resolved_connector_count',jsonb_array_length(items),'source_graph_runtime_reads',0,'global_lexical_class_mutation',false));
end;
$function$
