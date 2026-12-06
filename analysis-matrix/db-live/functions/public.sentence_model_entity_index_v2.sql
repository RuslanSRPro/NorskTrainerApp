-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb
CREATE OR REPLACE FUNCTION public.sentence_model_entity_index_v2(p_analysis jsonb)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
with entities as (
  select 'phrase'::text entity_type, x->>'id' entity_id, x->>'status' status, x->>'surface' surface, x->>'type' subtype,
         nullif(x->>'span_start','')::int span_start,nullif(x->>'span_end','')::int span_end,'phrase_build_v1'::text source_layer
  from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,phrase_build_v1,resolved_phrases}','[]'::jsonb)) x
  union all
  select 'phrase_hypothesis',x->>'id',x->>'status',x->>'surface',x->>'type',nullif(x->>'span_start','')::int,nullif(x->>'span_end','')::int,'phrase_build_v1'
  from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,phrase_build_v1,phrase_hypotheses}','[]'::jsonb)) x
  union all
  select 'construction',x->>'id',x->>'status',x->>'surface',x->>'family',nullif(x->>'span_start','')::int,nullif(x->>'span_end','')::int,'construction_recognition_v1'
  from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,construction_recognition_v1,constructions}','[]'::jsonb)) x
  union all
  select 'predicate',x->>'id',x->>'status',x->>'surface',x->>'predicate_kind',nullif(x->>'span_start','')::int,nullif(x->>'span_end','')::int,'predicate_build_v1'
  from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,predicate_build_v1,predicates}','[]'::jsonb)) x
  union all
  select 'predicate_hypothesis',x->>'id',x->>'status',x->>'surface',x->>'predicate_kind',nullif(x->>'span_start','')::int,nullif(x->>'span_end','')::int,'predicate_build_v1'
  from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,predicate_build_v1,predicate_hypotheses}','[]'::jsonb)) x
  union all
  select 'blocked_predicate',x->>'id',x->>'status',x->>'surface',x->>'predicate_kind',nullif(x->>'span_start','')::int,nullif(x->>'span_end','')::int,'predicate_build_v1'
  from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,predicate_build_v1,blocked_predicates}','[]'::jsonb)) x
  union all
  select 'clause',x->>'id',x->>'status',x->>'surface',x->>'clause_type',nullif(x->>'span_start','')::int,nullif(x->>'span_end','')::int,'clause_build_v1'
  from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,clause_build_v1,clauses}','[]'::jsonb)) x
  union all
  select 'clause_hypothesis',x->>'id',x->>'status',x->>'surface',x->>'clause_type',nullif(x->>'span_start','')::int,nullif(x->>'span_end','')::int,'clause_build_v1'
  from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,clause_build_v1,clause_hypotheses}','[]'::jsonb)) x
  union all
  select 'blocked_clause',x->>'id',x->>'status',x->>'surface',x->>'clause_type',nullif(x->>'span_start','')::int,nullif(x->>'span_end','')::int,'clause_build_v1'
  from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,clause_build_v1,blocked_clauses}','[]'::jsonb)) x
  union all
  select 'interpretation',x->>'id',x->>'status',x->>'surface',x->>'family',null::int,null::int,'interpretation_v2'
  from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,interpretation_v2,interpretations}','[]'::jsonb)) x
  union all
  select 'interpretation_hypothesis',x->>'id',x->>'status',x->>'surface',x->>'family',null::int,null::int,'interpretation_v2'
  from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,interpretation_v2,interpretation_hypotheses}','[]'::jsonb)) x
  union all
  select 'blocked_interpretation',x->>'id',x->>'status',x->>'surface',x->>'family',null::int,null::int,'interpretation_v2'
  from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,interpretation_v2,blocked_interpretations}','[]'::jsonb)) x
)
select coalesce(jsonb_agg(jsonb_build_object(
  'entity_type',entity_type,'entity_id',entity_id,'status',status,'surface',surface,'subtype',subtype,
  'span_start',span_start,'span_end',span_end,'source_layer',source_layer
) order by source_layer,entity_type,entity_id),'[]'::jsonb) from entities;
$function$
