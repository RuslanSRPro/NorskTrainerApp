-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb
CREATE OR REPLACE FUNCTION public.sentence_model_unresolved_index_v2(p_analysis jsonb)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
with u as (
  select 'construction_resolution_v1'::text source_layer,'construction_group'::text entity_type,x->>'group_id' entity_id,x->>'status' status,
         null::text surface,x->>'reason_code' reason_code,nullif(x->>'span_start','')::int span_start,nullif(x->>'span_end','')::int span_end,coalesce(x->'blocked_events','[]'::jsonb) blocked_events
  from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,construction_resolution_v1,resolution_groups}','[]'::jsonb)) x
  where x->>'status' in ('unresolved','blocked')
  union all
  select 'construction_resolution_v1','construction',x->>'construction_id','unresolved',x->>'surface',x->>'reason_code',null::int,null::int,'[]'::jsonb
  from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,construction_resolution_v1,construction_decisions}','[]'::jsonb)) x where x->>'decision'='unresolved'
  union all
  select 'predicate_build_v1','predicate',x->>'id',x->>'status',x->>'surface',x->>'reason_code',nullif(x->>'span_start','')::int,nullif(x->>'span_end','')::int,coalesce(x->'blocked_events','[]'::jsonb)
  from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,predicate_build_v1,predicate_hypotheses}','[]'::jsonb)) x
  union all
  select 'predicate_build_v1','predicate',x->>'id',x->>'status',x->>'surface',x->>'reason_code',nullif(x->>'span_start','')::int,nullif(x->>'span_end','')::int,coalesce(x->'blocked_events','[]'::jsonb)
  from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,predicate_build_v1,blocked_predicates}','[]'::jsonb)) x
  union all
  select 'clause_build_v1','clause',x->>'id',x->>'status',x->>'surface',x->>'reason_code',nullif(x->>'span_start','')::int,nullif(x->>'span_end','')::int,coalesce(x->'blocked_events','[]'::jsonb)
  from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,clause_build_v1,clause_hypotheses}','[]'::jsonb)) x
  union all
  select 'clause_build_v1','clause',x->>'id',x->>'status',x->>'surface',x->>'reason_code',nullif(x->>'span_start','')::int,nullif(x->>'span_end','')::int,coalesce(x->'blocked_events','[]'::jsonb)
  from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,clause_build_v1,blocked_clauses}','[]'::jsonb)) x
  union all
  select 'interpretation_v2','interpretation',x->>'id',x->>'status',x->>'surface',x->>'reason_code',null::int,null::int,coalesce(x->'blocked_events','[]'::jsonb)
  from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,interpretation_v2,interpretation_hypotheses}','[]'::jsonb)) x
  union all
  select 'interpretation_v2','interpretation',x->>'id',x->>'status',x->>'surface',x->>'reason_code',null::int,null::int,coalesce(x->'blocked_events','[]'::jsonb)
  from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,interpretation_v2,blocked_interpretations}','[]'::jsonb)) x
)
select coalesce(jsonb_agg(jsonb_build_object(
  'source_layer',source_layer,'entity_type',entity_type,'entity_id',entity_id,'status',status,'surface',surface,
  'reason_code',reason_code,'span_start',span_start,'span_end',span_end,'blocked_events',blocked_events
) order by source_layer,entity_type,entity_id),'[]'::jsonb) from u;
$function$
