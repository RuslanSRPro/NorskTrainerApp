-- live definition (pg_get_functiondef), overloads: 1

-- args: p_result jsonb
CREATE OR REPLACE FUNCTION public.project_legacy_grammar_shadow_v2(p_result jsonb)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
AS $function$
WITH sm AS (
  SELECT CASE
    WHEN jsonb_typeof(p_result->'sentence_model')='object'
    THEN p_result->'sentence_model'
    ELSE '{}'::jsonb
  END AS model
),
tokens AS (
  SELECT coalesce(
    jsonb_agg(
      jsonb_build_object(
        'ordinal',ord::integer,

        'surface',t->>'surface',

        'normalized_surface',
          public.normalize_surface_form(
            t->>'surface'
          ),

        'selected_lemma',
          CASE
            WHEN jsonb_typeof(
                   t->'selected_candidate'
                 )='object'
            THEN t#>>'{selected_candidate,lemma}'
            ELSE NULL
          END,

        -- Raw legacy selection remains observable.
        'source_selected_pos',
          CASE
            WHEN jsonb_typeof(
                   t->'selected_candidate'
                 )='object'
            THEN t#>>'{selected_candidate,pos}'
            ELSE NULL
          END,

        -- Canonical comparison POS.
        'selected_pos',
          CASE
            WHEN jsonb_typeof(
                   t->'selected_candidate'
                 )='object'
            THEN public.grammar_shadow_v2_normalize_pos(
                   t#>>'{selected_candidate,pos}'
                 )
            ELSE NULL
          END,

        'selection_status',
          coalesce(
            t#>>'{selected_candidate,selection_status}',
            t->>'resolution_status',
            t->>'selection_status'
          )
      )
      ORDER BY ord
    ),
    '[]'::jsonb
  ) AS value

  FROM sm

  CROSS JOIN LATERAL jsonb_array_elements(
    coalesce(
      sm.model->'tokens',
      '[]'::jsonb
    )
  ) WITH ORDINALITY x(t,ord)
),
clauses AS (
  SELECT coalesce(
    sm.model->'clauses',
    '[]'::jsonb
  ) AS value
  FROM sm
),
subjects AS (
  SELECT coalesce(
    sm.model->'subjects',
    '[]'::jsonb
  ) AS value
  FROM sm
),
predicates AS (
  SELECT coalesce(
    sm.model->'predicates',
    '[]'::jsonb
  ) AS value
  FROM sm
),
dependencies AS (
  SELECT coalesce(
    sm.model->'dependencies',
    '[]'::jsonb
  ) AS value
  FROM sm
)
SELECT jsonb_build_object(
  'projection_version',
    'grammar-shadow-common-v2.2',

  'source',
    'legacy',

  'engine_version',
    p_result->>'orchestrator_version',

  'tokens',
    (SELECT value FROM tokens),

  'token_count',
    jsonb_array_length(
      (SELECT value FROM tokens)
    ),

  'clauses',
    (SELECT value FROM clauses),

  'clause_count',
    jsonb_array_length(
      (SELECT value FROM clauses)
    ),

  'subjects',
    (SELECT value FROM subjects),

  'subject_count',
    jsonb_array_length(
      (SELECT value FROM subjects)
    ),

  'predicates',
    (SELECT value FROM predicates),

  'predicate_count',
    jsonb_array_length(
      (SELECT value FROM predicates)
    ),

  'dependencies',
    (SELECT value FROM dependencies),

  'dependency_count',
    jsonb_array_length(
      (SELECT value FROM dependencies)
    ),

  'diagnostic_codes',
    public.grammar_shadow_v2_diag_codes(
      coalesce(
        p_result->'diagnostics',
        '[]'::jsonb
      )
    ),

  'summary',
    coalesce(
      p_result->'summary',
      '{}'::jsonb
    )
);
$function$
