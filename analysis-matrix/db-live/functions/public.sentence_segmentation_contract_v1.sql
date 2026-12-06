-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.sentence_segmentation_contract_v1()
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select jsonb_build_object(
  'version','sentence-segmentation-v1',
  'input_contract','tokenization-contract-v2',
  'segmenter','segment_sentences_v1',
  'sentence_index',jsonb_build_object('base',1,'contiguous',true),
  'offsets',jsonb_build_object('unit','unicode_character','start_char','0_based_inclusive','end_char','0_based_exclusive'),
  'source_token_span',jsonb_build_object('inclusive',true,'global_indices',true),
  'terminal_candidates',jsonb_build_array('.','?','!','…'),
  'terminal_cluster','consecutive terminal candidates form one boundary',
  'closing_delimiters',jsonb_build_array('"','”','’','''','»',')',']','}'),
  'period_suppression',jsonb_build_object(
    'numeric_dotted_sequence',true,
    'prefix_abbreviations',jsonb_build_array('kl','ca','nr','dr','prof','fig','kap'),
    'single_letter_initials',true,
    'compound_abbreviations',jsonb_build_array('f.eks','bl.a','m.m','o.l'),
    'ambiguous_abbreviation_resolution','deferred_beyond_v1'
  ),
  'eof',jsonb_build_object('unterminated_final_segment_emitted',true,'is_complete',false),
  'whitespace',jsonb_build_object('outer_whitespace_excluded','by token offsets','internal_whitespace_preserved',true),
  'non_goals',jsonb_build_array('clause_detection','paragraph_segmentation','semantic_disambiguation','llm_boundary_inference')
);
$function$
