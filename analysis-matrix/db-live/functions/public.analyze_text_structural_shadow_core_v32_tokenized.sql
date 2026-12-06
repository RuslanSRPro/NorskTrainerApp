-- live definition (pg_get_functiondef), overloads: 1

-- args: p_text text, p_release_code text
CREATE OR REPLACE FUNCTION public.analyze_text_structural_shadow_core_v32_tokenized(p_text text, p_release_code text DEFAULT 'runtime-structural-v1.32'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_release_status text;
  v_structural_text text;
  v_source_tokens jsonb := '[]'::jsonb;
  v_adapter_tokens jsonb := '[]'::jsonb;
  v_core jsonb;
  v_enriched_tokens jsonb := '[]'::jsonb;
begin
  select status into v_release_status
  from public.grammar_runtime_releases
  where code=p_release_code;

  if v_release_status is null then
    raise exception 'Runtime release % not found',p_release_code;
  end if;

  if v_release_status not in ('build','golden','shadow','canary','active') then
    raise exception 'Structural V2 evaluator cannot use release status %',v_release_status;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
      'token_index',t.token_index,
      'token_type',t.token_type,
      'surface',t.surface,
      'normalized_token',t.normalized_token,
      'start_char',t.start_char,
      'end_char',t.end_char,
      'is_sentence_terminal_candidate',t.is_sentence_terminal_candidate
    ) order by t.token_index),'[]'::jsonb)
  into v_source_tokens
  from public.tokenize_text_v2(p_text) t;

  select
    coalesce(string_agg(a.token,' ' order by a.token_index),''),
    coalesce(jsonb_agg(jsonb_build_object(
      'token_index',a.token_index,
      'surface',a.token,
      'normalized_token',a.normalized_token,
      'source_token_index',a.source_token_index,
      'token_type',a.token_type,
      'start_char',a.start_char,
      'end_char',a.end_char
    ) order by a.token_index),'[]'::jsonb)
  into v_structural_text,v_adapter_tokens
  from public.tokenize_text_structural_v2(p_text) a;

  v_core := public.analyze_text_structural_shadow_core_v32(v_structural_text,p_release_code);

  select coalesce(jsonb_agg(
    t || jsonb_build_object(
      'source_token_index',(a->>'source_token_index')::integer,
      'token_type',a->>'token_type',
      'start_char',(a->>'start_char')::integer,
      'end_char',(a->>'end_char')::integer
    ) order by (t->>'token_index')::integer
  ),'[]'::jsonb)
  into v_enriched_tokens
  from jsonb_array_elements(coalesce(v_core->'tokens','[]'::jsonb)) t
  join jsonb_array_elements(v_adapter_tokens) a
    on (a->>'token_index')::integer=(t->>'token_index')::integer;

  v_core := jsonb_set(v_core,'{tokens}',v_enriched_tokens,true);
  v_core := jsonb_set(v_core,'{language_graph,tokens}',v_enriched_tokens,true);

  return v_core || jsonb_build_object(
    'engine_version','grammar-structural-shadow-v2',
    'release_code',p_release_code,
    'release_status',v_release_status,
    'input_text',p_text,
    'structural_projection_text',v_structural_text,
    'tokenizer',jsonb_build_object(
      'contract','tokenization-contract-v2',
      'boundary_revision','number-v1',
      'adapter','structural-tokenizer-adapter-v1'
    ),
    'source_tokens',v_source_tokens,
    'structural_token_map',v_adapter_tokens
  );
end;
$function$
