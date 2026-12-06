-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.structural_tokenizer_adapter_contract_v1()
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select jsonb_build_object(
    'version','structural-tokenizer-adapter-v1',
    'source_contract','tokenization-contract-v2',
    'source_tokenizer','tokenize_text_v2',
    'adapter','tokenize_text_structural_v2',
    'structural_token_types',jsonb_build_array('word','number'),
    'structural_index',jsonb_build_object('base',1,'contiguous',true),
    'source_identity',jsonb_build_object(
      'source_token_index','preserved',
      'start_char','preserved',
      'end_char','preserved'
    ),
    'non_lexical_tokens',jsonb_build_object(
      'types',jsonb_build_array('punctuation','symbol'),
      'structural_projection','excluded',
      'source_stream','preserved'
    ),
    'sentence_segmentation','not_performed',
    'runtime_scope',jsonb_build_object(
      'parent_releases_unchanged',jsonb_build_array('runtime-structural-v1','runtime-structural-v1.1'),
      'first_child_release','runtime-structural-v1.2'
    )
  );
$function$
