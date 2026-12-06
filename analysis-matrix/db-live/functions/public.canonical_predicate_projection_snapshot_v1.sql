-- live definition (pg_get_functiondef), overloads: 1

-- args: p_manifest_code text, p_rule_code text, p_source_candidate_code text
CREATE OR REPLACE FUNCTION public.canonical_predicate_projection_snapshot_v1(p_manifest_code text, p_rule_code text, p_source_candidate_code text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$

with source_row as (
  select
    c.id as candidate_id,
    e.candidate_code,
    c.status,
    c.requires_human_verification,
    c.source_section,
    c.extracted_payload,
    c.digital_model,
    e.execution_contract

  from public.grammar_knowledge_candidates c

  join public.grammar_knowledge_candidate_execution_v e
    on e.candidate_id = c.id

  where e.candidate_code =
    p_source_candidate_code
),

manifest_row as (
  select
    m.id as manifest_id,
    m.code as manifest_code,
    m.primary_candidate_id,
    m.runtime_family,
    m.execution_phase,
    m.execution_mode,
    m.constraint_strength,
    m.authoring_status,
    m.actions,

    m.ir_spec#>>'{source,primary_candidate_code}'
      as primary_candidate_code

  from public.grammar_runtime_manifests m

  where m.code =
    p_manifest_code
),

rule_row as (
  select
    r.id as rule_id,
    r.code as rule_code,
    r.runtime_manifest_id,
    r.pattern_type,
    r.rule_type,
    r.is_active,
    r.pattern,
    r.actions

  from public.grammar_rules r

  where r.code =
    p_rule_code
)

select jsonb_build_object(

  'version',
    'canonical-predicate-projection-snapshot-v1',

  'plane',
    'build_control',

  'read_only',
    true,

  'write_performed',
    false,

  'frozen_grammar_immutable',
    true,

  'historical_rule_interpretation_only',
    true,

  'source',
    coalesce(
      (
        select jsonb_build_object(
          'candidate_id',
            s.candidate_id,

          'candidate_code',
            s.candidate_code,

          'status',
            s.status,

          'requires_human_verification',
            s.requires_human_verification,

          'source_section',
            s.source_section,

          'extracted_payload',
            s.extracted_payload,

          'digital_model',
            s.digital_model,

          'execution_contract',
            s.execution_contract
        )

        from source_row s
      ),
      '{}'::jsonb
    ),

  'manifest_projection',
    coalesce(
      (
        select jsonb_build_object(
          'manifest_id',
            m.manifest_id,

          'manifest_code',
            m.manifest_code,

          'primary_candidate_id',
            m.primary_candidate_id,

          'primary_candidate_code',
            m.primary_candidate_code,

          'runtime_family',
            m.runtime_family,

          'execution_phase',
            m.execution_phase,

          'execution_mode',
            m.execution_mode,

          'constraint_strength',
            m.constraint_strength,

          'authoring_status',
            m.authoring_status,

          'actions',
            m.actions
        )

        from manifest_row m
      ),
      '{}'::jsonb
    ),

  'rule_projection',
    coalesce(
      (
        select jsonb_build_object(
          'rule_id',
            r.rule_id,

          'rule_code',
            r.rule_code,

          'runtime_manifest_id',
            r.runtime_manifest_id,

          'pattern_type',
            r.pattern_type,

          'rule_type',
            r.rule_type,

          'is_active',
            r.is_active,

          'pattern',
            r.pattern,

          'actions',
            r.actions
        )

        from rule_row r
      ),
      '{}'::jsonb
    ),

  'excluded_historical_fields',
    jsonb_build_array(
      'scope',
      'priority',
      'base_confidence',
      'compiler_version',
      'compile_hash',
      'legacy_predicate_builder',
      'clause_structure',
      'valency',
      'arguments'
    ),

  'safety',
    jsonb_build_object(
      'grammar_mutation_allowed',
        false,

      'manifest_mutation_allowed',
        false,

      'grammar_rule_mutation_allowed',
        false,

      'grammar_rule_materialization_performed',
        false,

      'production_activation_performed',
        false
    )
);

$function$
