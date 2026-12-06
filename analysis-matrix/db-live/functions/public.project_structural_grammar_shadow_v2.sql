-- live definition (pg_get_functiondef), overloads: 1

-- args: p_result jsonb
CREATE OR REPLACE FUNCTION public.project_structural_grammar_shadow_v2(p_result jsonb)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
AS $function$
WITH tokens AS (
  SELECT coalesce(
    jsonb_agg(
      jsonb_build_object(
        'ordinal',
          ord::integer,

        'surface',
          t->>'surface',

        'normalized_surface',
          coalesce(
            nullif(
              t->>'normalized',
              ''
            ),
            public.normalize_surface_form(
              t->>'surface'
            )
          ),

        'selected_lemma',
          coalesce(
            (
              SELECT c->>'lemma'

              FROM jsonb_array_elements(
                coalesce(
                  t#>'{surface_resolution,candidates}',
                  '[]'::jsonb
                )
              ) c

              ORDER BY
                coalesce(
                  (c->>'base_priority')::integer,
                  0
                ) DESC,
                c->>'lemma',
                c->>'source_pos'

              LIMIT 1
            ),

            (
              SELECT c->>'lemma'

              FROM jsonb_array_elements(
                coalesce(
                  t->'lexical_classes',
                  '[]'::jsonb
                )
              ) c

              ORDER BY
                coalesce(
                  (c->>'match_priority')::integer,
                  0
                ) DESC,
                coalesce(
                  (c->>'confidence')::numeric,
                  0
                ) DESC,
                c->>'class_code'

              LIMIT 1
            )
          ),

        -- Raw unambiguous source layer remains observable.
        'source_selected_pos',
          CASE
            WHEN coalesce(
              (
                t
                #>>
                '{surface_resolution,candidate_count}'
              )::integer,
              0
            )=1
            THEN
              t
              #>>
              '{surface_resolution,selected_source_pos}'

            ELSE NULL
          END,

        -- Best grammar lexical POS, if any.
        'grammar_pos',
          (
            SELECT
              public.grammar_shadow_v2_normalize_pos(
                c->>'grammar_pos'
              )

            FROM jsonb_array_elements(
              coalesce(
                t->'lexical_classes',
                '[]'::jsonb
              )
            ) c

            WHERE
              public.grammar_shadow_v2_normalize_pos(
                c->>'grammar_pos'
              ) IS NOT NULL

            ORDER BY
              coalesce(
                (c->>'match_priority')::integer,
                0
              ) DESC,
              coalesce(
                (c->>'confidence')::numeric,
                0
              ) DESC,
              c->>'class_code'

            LIMIT 1
          ),

        -- Effective POS:
        -- 1. explicit NRG reading
        -- 2. grammar lexical-class reading
        -- 3. single source reading
        'selected_pos',
          coalesce(
            public.grammar_shadow_v2_normalize_pos(
              t
              #>>
              '{nrg_resolution,selected_nrg_pos}'
            ),

            (
              SELECT
                public.grammar_shadow_v2_normalize_pos(
                  c->>'grammar_pos'
                )

              FROM jsonb_array_elements(
                coalesce(
                  t->'lexical_classes',
                  '[]'::jsonb
                )
              ) c

              WHERE
                public.grammar_shadow_v2_normalize_pos(
                  c->>'grammar_pos'
                ) IS NOT NULL

              ORDER BY
                coalesce(
                  (c->>'match_priority')::integer,
                  0
                ) DESC,
                coalesce(
                  (c->>'confidence')::numeric,
                  0
                ) DESC,
                c->>'class_code'

              LIMIT 1
            ),

            CASE
              WHEN coalesce(
                (
                  t
                  #>>
                  '{surface_resolution,candidate_count}'
                )::integer,
                0
              )=1

              THEN
                public.grammar_shadow_v2_normalize_pos(
                  t
                  #>>
                  '{surface_resolution,selected_source_pos}'
                )

              ELSE NULL
            END
          ),

        'selection_status',
          CASE
            WHEN
              public.grammar_shadow_v2_normalize_pos(
                t
                #>>
                '{nrg_resolution,selected_nrg_pos}'
              ) IS NOT NULL

            THEN 'nrg_resolved'


            WHEN EXISTS (
              SELECT 1

              FROM jsonb_array_elements(
                coalesce(
                  t->'lexical_classes',
                  '[]'::jsonb
                )
              ) c

              WHERE
                public.grammar_shadow_v2_normalize_pos(
                  c->>'grammar_pos'
                ) IS NOT NULL
            )

            THEN 'grammar_lexical_class'


            WHEN coalesce(
              (
                t
                #>>
                '{surface_resolution,candidate_count}'
              )::integer,
              0
            )=1

            AND
              public.grammar_shadow_v2_normalize_pos(
                t
                #>>
                '{surface_resolution,selected_source_pos}'
              ) IS NOT NULL

            THEN 'single_surface_candidate'


            ELSE
              coalesce(
                t
                #>>
                '{surface_resolution,resolution_status}',
                'unresolved'
              )
          END
      )

      ORDER BY ord
    ),

    '[]'::jsonb
  ) AS value

  FROM jsonb_array_elements(
    coalesce(
      p_result->'tokens',
      '[]'::jsonb
    )
  ) WITH ORDINALITY x(t,ord)
),

lg AS (
  SELECT CASE
    WHEN jsonb_typeof(
           p_result->'language_graph'
         )='object'
    THEN p_result->'language_graph'
    ELSE '{}'::jsonb
  END AS graph
)

SELECT jsonb_build_object(
  'projection_version',
    'grammar-shadow-common-v2.2',

  'source',
    'structural',

  'engine_version',
    p_result->>'engine_version',

  'release_code',
    p_result->>'release_code',

  'tokens',
    (SELECT value FROM tokens),

  'token_count',
    jsonb_array_length(
      (SELECT value FROM tokens)
    ),

  'phrases',
    coalesce(
      (
        SELECT graph->'phrases'
        FROM lg
      ),
      '[]'::jsonb
    ),

  'phrase_count',
    jsonb_array_length(
      coalesce(
        (
          SELECT graph->'phrases'
          FROM lg
        ),
        '[]'::jsonb
      )
    ),

  'clauses',
    coalesce(
      (
        SELECT graph->'clauses'
        FROM lg
      ),
      '[]'::jsonb
    ),

  'clause_count',
    jsonb_array_length(
      coalesce(
        (
          SELECT graph->'clauses'
          FROM lg
        ),
        '[]'::jsonb
      )
    ),

  'subject_count',
    (
      SELECT count(*)::integer

      FROM jsonb_array_elements(
        coalesce(
          (
            SELECT graph->'clauses'
            FROM lg
          ),
          '[]'::jsonb
        )
      ) c

      WHERE
        c->>'subject_token_index'
        IS NOT NULL
    ),

  'predicate_count',
    (
      SELECT count(*)::integer

      FROM jsonb_array_elements(
        coalesce(
          (
            SELECT graph->'phrases'
            FROM lg
          ),
          '[]'::jsonb
        )
      ) p

      WHERE
        p->>'role'='predicate'
    ),

  'dependencies',
    coalesce(
      (
        SELECT graph->'dependencies'
        FROM lg
      ),
      '[]'::jsonb
    ),

  'dependency_count',
    jsonb_array_length(
      coalesce(
        (
          SELECT graph->'dependencies'
          FROM lg
        ),
        '[]'::jsonb
      )
    ),

  'schemas',
    coalesce(
      (
        SELECT jsonb_agg(
          DISTINCT c->>'schema'
          ORDER BY c->>'schema'
        )

        FROM jsonb_array_elements(
          coalesce(
            (
              SELECT graph->'clauses'
              FROM lg
            ),
            '[]'::jsonb
          )
        ) c

        WHERE
          nullif(
            c->>'schema',
            ''
          ) IS NOT NULL
      ),
      '[]'::jsonb
    ),

  'morph_resolutions',
    coalesce(
      (
        SELECT graph->'morph_resolutions'
        FROM lg
      ),
      '[]'::jsonb
    ),

  'diagnostic_codes',
    public.grammar_shadow_v2_diag_codes(
      coalesce(
        p_result->'diagnostics',
        '[]'::jsonb
      )
    )
);
$function$
