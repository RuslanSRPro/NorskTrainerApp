-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.tokenizer_contract_v2()
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select jsonb_build_object(
    'version','tokenization-contract-v2',
    'boundary_revision','number-v1',
    'decision',jsonb_build_object(
      'code','ADR-tokenization-v2-number-v1',
      'status','accepted_for_component_golden',
      'scope','tokenizer_only',
      'rationale','Separate lexical words from simple numeric runs without prematurely interpreting decimal, time, percent, signed or date expressions.'
    ),
    'tokenizer','tokenize_text_v2',
    'token_index',jsonb_build_object('base',1,'contiguous',true),
    'offsets',jsonb_build_object('unit','unicode_character','start_char','0_based_inclusive','end_char','0_based_exclusive'),
    'token_types',jsonb_build_array('word','number','punctuation','symbol'),
    'word',jsonb_build_object('start_class','alphabetic','normalization','lower(surface)','internal_connectors',jsonb_build_array('-', '''', '’'),'connector_rule','kept only between alphanumeric characters'),
    'number',jsonb_build_object('pattern','ASCII digit run [0-9]+','normalization','surface unchanged','decimal_interpretation','deferred','time_interpretation','deferred','signed_number_interpretation','deferred','percent_interpretation','deferred','date_interpretation','deferred'),
    'punctuation',jsonb_build_object('separate_tokens',true,'normalized_token',null,'one_mark_per_token',true),
    'symbol',jsonb_build_object('separate_tokens',true,'normalized_token',null),
    'whitespace',jsonb_build_object('emitted',false,'recoverable_from_offsets',true),
    'sentence_terminal_candidates',jsonb_build_array('.','?','!','…'),
    'sentence_segmentation','not_performed_by_tokenizer',
    'runtime_integration',jsonb_build_object(
      'structural_adapter','structural-tokenizer-adapter-v1',
      'first_integrated_release','runtime-structural-v1.2',
      'parent_releases_unchanged',jsonb_build_array('runtime-structural-v1','runtime-structural-v1.1')
    ),
    'legacy_compatibility',jsonb_build_object('tokenize_text_simple','unchanged','runtime-structural-v1','unchanged','runtime-structural-v1.1','unchanged')
  );
$function$
