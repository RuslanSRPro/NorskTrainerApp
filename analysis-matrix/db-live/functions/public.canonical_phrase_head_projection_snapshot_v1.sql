-- live definition (pg_get_functiondef), overloads: 1

-- args: p_manifest_code text, p_source_candidate_code text, p_inventory_candidate_code text, p_pos text
CREATE OR REPLACE FUNCTION public.canonical_phrase_head_projection_snapshot_v1(p_manifest_code text, p_source_candidate_code text, p_inventory_candidate_code text, p_pos text)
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

inventory_row as (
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
    p_inventory_candidate_code
),

manifest_row as (
  select
    m.id,
    m.code,
    m.authoring_status,
    m.runtime_family,
    m.execution_phase,
    m.constraint_strength,

    -- Only the structural action mapping is exposed.
    -- Historical dependencies/build strategy are intentionally excluded.
    m.actions,

    m.ir_spec#>>'{source,primary_candidate_code}'
      as primary_candidate_code,

    coalesce(
      m.ir_spec#>'{source,supporting_candidate_codes}',
      '[]'::jsonb
    ) as supporting_candidate_codes

  from public.grammar_runtime_manifests m

  where m.code = p_manifest_code
),

registry_rows as (
  select
    r.pos,
    r.form_key,
    r.form_scope,
    r.canonical_features,
    r.provenance_policy

  from public.grammar_morph_form_registry_v1 r

  where r.pos = p_pos
    and r.form_scope = 'token'
)

select jsonb_build_object(

  'version',
    'canonical-phrase-head-projection-snapshot-v1',

  'plane',
    'build_control',

  'read_only',
    true,

  'write_performed',
    false,

  'frozen_grammar_immutable',
    true,

  'historical_manifest_interpretation_only',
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

  'morphology_inventory',
    coalesce(
      (
        select jsonb_build_object(
          'candidate_id',
            i.candidate_id,

          'candidate_code',
            i.candidate_code,

          'status',
            i.status,

          'requires_human_verification',
            i.requires_human_verification,

          'source_section',
            i.source_section,

          'extracted_payload',
            i.extracted_payload,

          'digital_model',
            i.digital_model,

          'execution_contract',
            i.execution_contract
        )

        from inventory_row i
      ),
      '{}'::jsonb
    ),

  'manifest_projection',
    coalesce(
      (
        select jsonb_build_object(
          'manifest_id',
            m.id,

          'manifest_code',
            m.code,

          'authoring_status',
            m.authoring_status,

          'runtime_family',
            m.runtime_family,

          'execution_phase',
            m.execution_phase,

          'constraint_strength',
            m.constraint_strength,

          'primary_candidate_code',
            m.primary_candidate_code,

          'supporting_candidate_codes',
            m.supporting_candidate_codes,

          'actions',
            m.actions
        )

        from manifest_row m
      ),
      '{}'::jsonb
    ),

  'morph_registry',
    coalesce(
      (
        select jsonb_agg(
          jsonb_build_object(
            'pos',
              r.pos,

            'form_key',
              r.form_key,

            'form_scope',
              r.form_scope,

            'canonical_features',
              r.canonical_features,

            'provenance_policy',
              r.provenance_policy
          )
          order by r.form_key
        )

        from registry_rows r
      ),
      '[]'::jsonb
    ),

  'excluded_historical_fields',
    jsonb_build_array(
      'dependencies',
      'bindings',
      'condition',
      'compiler',
      'compiled_rule',
      'build_strategy',
      'transparent_lexical_classes',
      'max_gap'
    ),

  'safety',
    jsonb_build_object(
      'grammar_mutation_allowed',
        false,

      'manifest_mutation_allowed',
        false,

      'grammar_rule_materialization_performed',
        false,

      'production_activation_performed',
        false
    )
);

$function$
