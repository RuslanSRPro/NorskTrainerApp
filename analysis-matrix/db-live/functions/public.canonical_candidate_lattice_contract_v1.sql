-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.canonical_candidate_lattice_contract_v1()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
  select jsonb_build_object(
    'release_code', 'runtime-structural-v1.40',
    'capability', 'Lexical / Morphology / POS Candidate Lattice V1',
    'graph_version', 'canonical-language-graph-v1',
    'producer', 'canonical_candidate_lattice_v1',
    'source_of_truth', jsonb_build_array('lexemes','lexeme_form_variants','verb_forms','noun_forms','adjective_forms','grammar_morph_form_registry_v1'),
    'invariants', jsonb_build_object(
      'no_retokenization', true,
      'stable_token_ids_required', true,
      'source_pos_is_evidence_not_authority', true,
      'form_match_does_not_prove_lexical_identity', true,
      'variant_only_mapping_requires_sense_validation', true,
      'single_candidate_not_auto_resolved', true,
      'parser_uncertainty_not_learner_error', true,
      'no_new_lexical_truth_table', true
    ),
    'states', jsonb_build_array('candidate','resolved','rejected','blocked','ambiguous'),
    'next_capability', 'Bounded Constraint Propagation Engine V1'
  );
$function$
