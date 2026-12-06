-- live definition (pg_get_functiondef), overloads: 1

-- args: p_text text, p_release_code text
CREATE OR REPLACE FUNCTION public.analyze_text_structural_shadow_v32_document(p_text text, p_release_code text DEFAULT 'runtime-structural-v1.32'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_release_status text;
  v_source_tokens jsonb := '[]'::jsonb;
  v_sentences jsonb := '[]'::jsonb;
  v_sentence record;
  v_analysis jsonb;
  v_sentence_entry jsonb;
  v_sentence_count integer := 0;
  v_complete_count integer := 0;
  v_diag_count integer := 0;
begin
  select status into v_release_status
  from public.grammar_runtime_releases
  where code=p_release_code;

  if v_release_status is null then raise exception 'Runtime release % not found',p_release_code; end if;
  if v_release_status not in ('build','golden','shadow','canary','active') then
    raise exception 'Structural V3 evaluator cannot use release status %',v_release_status;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'token_index',t.token_index,'token_type',t.token_type,'surface',t.surface,
    'normalized_token',t.normalized_token,'start_char',t.start_char,'end_char',t.end_char,
    'is_sentence_terminal_candidate',t.is_sentence_terminal_candidate
  ) order by t.token_index),'[]'::jsonb)
  into v_source_tokens
  from public.tokenize_text_v2(p_text) t;

  for v_sentence in select * from public.segment_sentences_v1(p_text) order by sentence_index loop
    v_sentence_count := v_sentence_count+1;
    if v_sentence.is_complete then v_complete_count:=v_complete_count+1; end if;

    v_analysis := public.analyze_text_structural_shadow_v32_sentence(v_sentence.sentence_text,p_release_code);
    v_diag_count := v_diag_count + jsonb_array_length(coalesce(v_analysis->'diagnostics','[]'::jsonb));

    v_sentence_entry := jsonb_build_object(
      'sentence_index',v_sentence.sentence_index,
      'text',v_sentence.sentence_text,
      'start_char',v_sentence.start_char,
      'end_char',v_sentence.end_char,
      'start_source_token_index',v_sentence.start_source_token_index,
      'end_source_token_index',v_sentence.end_source_token_index,
      'boundary_type',v_sentence.boundary_type,
      'terminal_surface',v_sentence.terminal_surface,
      'terminal_source_token_indices',v_sentence.terminal_source_token_indices,
      'is_complete',v_sentence.is_complete,
      'analysis',v_analysis
    );
    v_sentences := v_sentences || jsonb_build_array(v_sentence_entry);
  end loop;

  return jsonb_build_object(
    'mode','structural_document_shadow',
    'status',case when v_sentence_count=0 then 'empty' else 'ready_structural_document_shadow' end,
    'engine_version','grammar-structural-shadow-v3',
    'release_code',p_release_code,
    'release_status',v_release_status,
    'input_text',p_text,
    'tokenizer',jsonb_build_object('contract','tokenization-contract-v2','adapter','structural-tokenizer-adapter-v1'),
    'sentence_segmentation',jsonb_build_object('contract','sentence-segmentation-v1','segmenter','segment_sentences_v1'),
    'source_tokens',v_source_tokens,
    'document_graph',jsonb_build_object(
      'version','document-graph-v1',
      'sentences',v_sentences,
      'summary',jsonb_build_object(
        'sentence_count',v_sentence_count,
        'complete_sentence_count',v_complete_count,
        'incomplete_sentence_count',v_sentence_count-v_complete_count,
        'diagnostic_count',v_diag_count
      )
    )
  );
end;
$function$
