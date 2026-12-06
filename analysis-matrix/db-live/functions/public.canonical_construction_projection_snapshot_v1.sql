-- live definition (pg_get_functiondef), overloads: 1

-- args: p_template_code text, p_reference_codes text[], p_pos text
CREATE OR REPLACE FUNCTION public.canonical_construction_projection_snapshot_v1(p_template_code text, p_reference_codes text[], p_pos text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$

with template_row as (
  select
    t.template_code,
    t.execution_role,
    t.candidate_codes,
    t.model_type,
    t.semantic_category,
    t.pattern_type,
    t.rule_type,
    t.builder_contract,
    t.capability_status,
    t.required_capabilities,
    t.approval_status,
    t.notes

  from public.grammar_scoped_operator_templates_v1 t
  where t.template_code = p_template_code
),

candidate_rows as (
  select
    c.id as candidate_id,
    e.candidate_code,

    c.status,
    c.requires_human_verification,
    c.source_section,

    c.extracted_payload,
    c.digital_model,

    e.execution_contract

  from template_row t

  join public.grammar_knowledge_candidate_execution_v e
    on e.candidate_code = any(t.candidate_codes)

  join public.grammar_knowledge_candidates c
    on c.id = e.candidate_id
),

reference_rows as (
  select
    c.id as candidate_id,
    e.candidate_code,

    c.status,
    c.requires_human_verification,
    c.source_section,

    c.extracted_payload,
    c.digital_model,

    e.execution_contract

  from public.grammar_knowledge_candidate_execution_v e

  join public.grammar_knowledge_candidates c
    on c.id = e.candidate_id

  where e.candidate_code = any(
    coalesce(
      p_reference_codes,
      array[]::text[]
    )
  )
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
    'canonical-construction-projection-snapshot-v1',

  'write_performed',
    false,

  'read_only',
    true,

  'plane',
    'build_control',

  'frozen_grammar_immutable',
    true,

  'template',
    coalesce(
      (
        select jsonb_build_object(
          'template_code',
            t.template_code,

          'execution_role',
            t.execution_role,

          'candidate_codes',
            to_jsonb(t.candidate_codes),

          'model_type',
            t.model_type,

          'semantic_category',
            t.semantic_category,

          'pattern_type',
            t.pattern_type,

          'rule_type',
            t.rule_type,

          'builder_contract',
            t.builder_contract,

          'capability_status',
            t.capability_status,

          'required_capabilities',
            t.required_capabilities,

          'approval_status',
            t.approval_status,

          'notes',
            t.notes
        )
        from template_row t
      ),
      '{}'::jsonb
    ),

  'candidates',
    coalesce(
      (
        select jsonb_agg(
          jsonb_build_object(
            'candidate_id',
              r.candidate_id,

            'candidate_code',
              r.candidate_code,

            'status',
              r.status,

            'requires_human_verification',
              r.requires_human_verification,

            'source_section',
              r.source_section,

            'extracted_payload',
              r.extracted_payload,

            'digital_model',
              r.digital_model,

            'execution_contract',
              r.execution_contract
          )
          order by r.candidate_code
        )
        from candidate_rows r
      ),
      '[]'::jsonb
    ),

  'reference_facts',
    coalesce(
      (
        select jsonb_agg(
          jsonb_build_object(
            'candidate_id',
              r.candidate_id,

            'candidate_code',
              r.candidate_code,

            'status',
              r.status,

            'requires_human_verification',
              r.requires_human_verification,

            'source_section',
              r.source_section,

            'extracted_payload',
              r.extracted_payload,

            'digital_model',
              r.digital_model,

            'execution_contract',
              r.execution_contract
          )
          order by r.candidate_code
        )
        from reference_rows r
      ),
      '[]'::jsonb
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

  'safety',
    jsonb_build_object(
      'grammar_mutation_allowed',
        false,

      'manifest_materialization_performed',
        false,

      'grammar_rule_materialization_performed',
        false,

      'production_activation_performed',
        false
    )
);

$function$
