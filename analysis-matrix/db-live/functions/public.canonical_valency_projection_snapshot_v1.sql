-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.canonical_valency_projection_snapshot_v1()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
with selected as (
  select
    g.id,
    g.source_section,
    g.status,
    g.requires_human_verification,

    g.extracted_payload ->> 'candidate_code'
      as candidate_code,

    g.extracted_payload,

    g.digital_model,

    g.execution_contract,

    g.digital_model #>> '{model,type}'
      as model_type,

    g.digital_model #>> '{model,subtype}'
      as model_subtype,

    g.digital_model #>> '{model,property_domain}'
      as property_domain,

    g.digital_model #>> '{model,grammar_category}'
      as grammar_category,

    g.digital_model #>> '{model,semantic_category}'
      as semantic_category,

    g.execution_contract #>> '{audit,disposition}'
      as disposition,

    g.execution_contract #>> '{execution,role}'
      as execution_role

  from public.grammar_knowledge_candidates g

  where
    g.status = 'source_verified'

    and g.requires_human_verification
      is not true

    and (
      g.extracted_payload ->> 'candidate_code'
    ) = any (
      array[
        -- ------------------------------------------------------------
        -- Valency ontology/reference
        -- ------------------------------------------------------------
        'verb.valency.definition_and_classes',
        'verb.valency.subject_not_complement',

        -- ------------------------------------------------------------
        -- Runtime-ready lexical / occurrence frame evidence
        -- ------------------------------------------------------------
        'verb.valency.avalent_dummy_det',
        'verb.complementation.valency_bound_adverbial_complements',

        -- ------------------------------------------------------------
        -- General argument-structure definitions
        -- ------------------------------------------------------------
        'sentence.direct_object.definition.verb_complement',
        'sentence.object.classification.direct_vs_indirect',
        'sentence.indirect_object.core.direct_object_dependency',
        'sentence.indirect_object.form.nominal_or_prepositional'
      ]::text[]
    )
),

projected as (
  select
    jsonb_build_object(
      'candidate_id',
        id,

      'candidate_code',
        candidate_code,

      'source_section',
        source_section,

      'status',
        status,

      'requires_human_verification',
        requires_human_verification,

      'model_type',
        model_type,

      'model_subtype',
        model_subtype,

      'property_domain',
        property_domain,

      'grammar_category',
        grammar_category,

      'semantic_category',
        semantic_category,

      'disposition',
        disposition,

      'execution_role',
        execution_role,

      'extracted_payload',
        extracted_payload,

      'digital_model',
        digital_model,

      'execution_contract',
        execution_contract
    ) as payload,

    candidate_code

  from selected
)

select jsonb_build_object(
  'version',
    'canonical-valency-projection-snapshot-v1',

  'plane',
    'build_control',

  'read_only',
    true,

  'write_performed',
    false,

  'frozen_grammar_immutable',
    true,

  'materialization_performed',
    false,

  'historical_rule_activation_performed',
    false,

  -- ------------------------------------------------------------------
  -- Reference ontology only.
  --
  -- These define vocabulary / structural distinctions.
  -- They do NOT themselves become occurrence evidence.
  -- ------------------------------------------------------------------

  'ontology_reference',
    coalesce(
      (
        select jsonb_agg(
          payload
          order by candidate_code
        )

        from projected

        where candidate_code = any(
          array[
            'verb.valency.definition_and_classes',
            'verb.valency.subject_not_complement'
          ]::text[]
        )
      ),
      '[]'::jsonb
    ),

  -- ------------------------------------------------------------------
  -- Runtime-eligible source-backed frame evidence.
  --
  -- These may later generate candidate predicate frames when bound
  -- to an exact lexical/predicate occurrence.
  -- ------------------------------------------------------------------

  'runtime_frame_sources',
    coalesce(
      (
        select jsonb_agg(
          payload
          order by candidate_code
        )

        from projected

        where candidate_code = any(
          array[
            'verb.valency.avalent_dummy_det',
            'verb.complementation.valency_bound_adverbial_complements'
          ]::text[]
        )
      ),
      '[]'::jsonb
    ),

  -- ------------------------------------------------------------------
  -- General argument-structure source facts.
  --
  -- These define relationships/constraints only.
  -- They are NOT an instruction to guess arguments from position.
  -- ------------------------------------------------------------------

  'argument_structure_sources',
    coalesce(
      (
        select jsonb_agg(
          payload
          order by candidate_code
        )

        from projected

        where candidate_code = any(
          array[
            'sentence.direct_object.definition.verb_complement',
            'sentence.object.classification.direct_vs_indirect',
            'sentence.indirect_object.core.direct_object_dependency',
            'sentence.indirect_object.form.nominal_or_prepositional'
          ]::text[]
        )
      ),
      '[]'::jsonb
    ),

  -- ------------------------------------------------------------------
  -- Ownership boundaries.
  -- ------------------------------------------------------------------

  'deferred_families',
    jsonb_build_array(
      'subject_identification',
      'object_word_order_diagnostics',
      'indirect_object_word_order',
      'semantic_role_assignment',
      'passive_argument_mapping',
      'control_and_raising',
      'argument_ellipsis_and_gap_recovery',
      'chapter11_complement_classes',
      'information_structure',
      'lexical_valency_exceptions',
      'copular_predicative_structure'
    ),

  'ownership',
    jsonb_build_object(
      'subject',
        'valency_participant_not_verb_complement',

      'verb_complements',
        'valency_bound_constituents_inside_predicate',

      'direct_object',
        'verb_complement_licensed_by_main_verb',

      'indirect_object',
        'argument_with_direct_object_dependency',

      'lexical_frame_authority',
        'frozen_source_digital_model_until_dedicated_store_exists'
    ),

  'safety',
    jsonb_build_object(
      'grammar_knowledge_mutated',
        false,

      'grammar_rule_materialized',
        false,

      'legacy_parser_authority',
        false,

      'clause_layer_required',
        false,

      'word_order_used_as_primary_argument_authority',
        false,

      'absence_of_argument_evidence_means_rejection',
        false,

      'candidate_may_resolve_without_evidence',
        false
    )
);
$function$
