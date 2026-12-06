-- live definition (pg_get_functiondef), overloads: 1

-- args: p_sentence jsonb
CREATE OR REPLACE FUNCTION public.sentence_model_token_projection_v2(p_sentence jsonb)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
with a as (
  select coalesce(p_sentence->'analysis','{}'::jsonb) analysis,
         coalesce(nullif(p_sentence->>'start_char','')::int,0) doc_sentence_start,
         coalesce(nullif(p_sentence->>'start_source_token_index','')::int,1) doc_source_token_start
), src as (
  select s tok
  from a, jsonb_array_elements(coalesce(a.analysis->'source_tokens','[]'::jsonb)) s
), enriched as (
  select
    src.tok,
    lg,
    m,
    pos,
    a.doc_sentence_start,
    a.doc_source_token_start
  from a, src
  left join lateral (
    select x lg from jsonb_array_elements(coalesce(a.analysis#>'{language_graph,tokens}','[]'::jsonb)) x
    where nullif(x->>'token_index','')::int=nullif(src.tok->>'token_index','')::int limit 1
  ) l on true
  left join lateral (
    select x m from jsonb_array_elements(coalesce(a.analysis#>'{language_graph,morphology_v1}','[]'::jsonb)) x
    where nullif(x->>'token_index','')::int=nullif(src.tok->>'token_index','')::int limit 1
  ) mm on true
  left join lateral (
    select x pos from jsonb_array_elements(coalesce(a.analysis#>'{language_graph,structural_pos_v1,refined_local_pos}','[]'::jsonb)) x
    where nullif(x->>'token_index','')::int=nullif(src.tok->>'token_index','')::int limit 1
  ) pp on true
)
select coalesce(jsonb_agg(jsonb_build_object(
  'id','tok:'||(tok->>'token_index'),
  'token_index',nullif(tok->>'token_index','')::int,
  'document_source_token_index',doc_source_token_start + nullif(tok->>'token_index','')::int - 1,
  'surface',tok->>'surface',
  'normalized',tok->'normalized_token',
  'token_type',tok->>'token_type',
  'is_sentence_terminal_candidate',coalesce((tok->>'is_sentence_terminal_candidate')::boolean,false),
  'sentence_start_char',nullif(tok->>'start_char','')::int,
  'sentence_end_char',nullif(tok->>'end_char','')::int,
  'document_start_char',doc_sentence_start + nullif(tok->>'start_char','')::int,
  'document_end_char',doc_sentence_start + nullif(tok->>'end_char','')::int,
  'analysis_status',case when lg is null then 'surface_only' else 'analyzed' end,
  'morphology',case when m is null then null else jsonb_build_object(
      'status',m->>'status','confidence',m->'confidence','selected_lemma',m->'selected_lemma',
      'selected_source_pos',m->'selected_source_pos','selected_reading_id',m->'selected_reading_id',
      'selected_candidate_id',m->'selected_candidate_id','features',m#>'{selected_reading,features}'
    ) end,
  'pos',case when pos is null then null else jsonb_build_object(
      'status',pos->>'status','confidence',pos->'confidence','selected_grammar_pos',pos->'selected_grammar_pos',
      'competing_pos',coalesce(pos->'competing_pos','[]'::jsonb),'reason_code',pos->'reason_code',
      'selected_source_candidate_ids',coalesce(pos->'selected_source_candidate_ids','[]'::jsonb)
    ) end,
  'lexical_classes',coalesce((select jsonb_agg(jsonb_build_object(
      'class_code',c->>'class_code','grammar_pos',c->>'grammar_pos','lemma',c->>'lemma','confidence',c->'confidence','class_type',c->>'class_type'
    ) order by c->>'class_code') from jsonb_array_elements(coalesce(lg->'lexical_classes','[]'::jsonb)) c),'[]'::jsonb)
) order by nullif(tok->>'token_index','')::int),'[]'::jsonb)
from enriched;
$function$
