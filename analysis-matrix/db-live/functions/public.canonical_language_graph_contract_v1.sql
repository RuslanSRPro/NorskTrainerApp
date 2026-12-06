-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.canonical_language_graph_contract_v1()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
  select contract || jsonb_build_object(
    'producers', coalesce((
      select jsonb_agg(jsonb_build_object(
        'producer_code', producer_code,
        'producer_version', producer_version,
        'source_layer_code', source_layer_code,
        'adapter_status', adapter_status,
        'runtime_bound', runtime_bound,
        'emits_node_types', emits_node_types,
        'emits_edge_relations', emits_edge_relations,
        'consumes_fact_types', consumes_fact_types,
        'contract', contract
      ) order by producer_code)
      from public.grammar_language_graph_producer_registry_v1
      where adapter_status <> 'deprecated'
    ), '[]'::jsonb)
  )
  from public.grammar_language_contract_registry_v1
  where contract_code = 'canonical-language-graph-v1';
$function$
