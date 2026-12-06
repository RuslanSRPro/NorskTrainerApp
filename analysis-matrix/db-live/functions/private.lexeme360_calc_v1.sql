-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_ids uuid[]
CREATE OR REPLACE FUNCTION private.lexeme360_calc_v1(p_lexeme_ids uuid[])
 RETURNS TABLE(id uuid, ready_count integer, candidate_count integer, display_root text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
-- D10_lexeme360_queue_v1 (02.11.2026): the 360 calculation for the given cards. Text of the
-- calculation (family_pairs .. calculated) is copied unchanged from refresh_lexeme360_expression_update_batch_v1.
  WITH affected_lexemes AS MATERIALIZED (
    SELECT DISTINCT x AS id FROM unnest(p_lexeme_ids) AS x WHERE x IS NOT NULL
  ),
  family_pairs AS MATERIALIZED (
    SELECT affected.id AS lexeme_id, family.root_lexeme_id
    FROM affected_lexemes affected
    CROSS JOIN LATERAL private.lexeme360_roots_for_lexeme_v2(affected.id) family
  ),
  relevant_roots AS MATERIALIZED (
    SELECT DISTINCT root_lexeme_id FROM family_pairs
  ),
  expression_flags AS MATERIALIZED (
    SELECT
      binding.root_lexeme_id,
      expression.id AS expression_id, expression.lexeme_id AS target_lexeme_id, /* C-1201-05 */
      private.normalize_lexeme360_root_v1(root.lemma) AS display_root,
      (
        expression.verification_status IN
          ('multi_source', 'authoritative', 'usage_verified')
        AND nullif(btrim(expression.lemma), '') IS NOT NULL
        AND root.id IS NOT NULL
        AND private.lexeme360_subtype_is_displayable_v1(
          expression.expression_subtype, true
        )
        AND target.id IS NOT NULL
        AND target.is_learning_lexeme IS NOT FALSE
        AND coalesce(target.dictionary_status, 'active') = 'active'
      ) AS ready,
      (
        private.lexeme360_candidate_is_displayable_v1(to_jsonb(expression))
        OR (
          expression.verification_status IN
            ('multi_source', 'authoritative', 'usage_verified')
          AND target.id IS NOT NULL
          AND target.is_learning_lexeme IS FALSE
          AND coalesce(target.dictionary_status, 'active') = 'active'
          AND private.lexeme360_subtype_is_displayable_v1(
            expression.expression_subtype, true
          )
        )
      ) AS candidate
    FROM relevant_roots relevant
    JOIN private.lexeme360_expression_roots_v1 binding
      ON binding.root_lexeme_id = relevant.root_lexeme_id
    JOIN public.expression_catalog expression
      ON expression.id = binding.expression_id
    LEFT JOIN public.lexemes root ON root.id = binding.root_lexeme_id
    LEFT JOIN public.lexemes target ON target.id = expression.lexeme_id
  ),
  calculated AS (
    SELECT
      affected.id,
      count(DISTINCT flags.expression_id) FILTER (WHERE flags.ready)::integer
        AS ready_count,
      count(DISTINCT flags.expression_id) FILTER (WHERE flags.candidate)::integer
        AS candidate_count,
      min(flags.display_root) FILTER (WHERE flags.ready) AS display_root
    FROM affected_lexemes affected
    LEFT JOIN family_pairs family ON family.lexeme_id = affected.id
    LEFT JOIN expression_flags flags
      ON flags.root_lexeme_id = family.root_lexeme_id AND flags.target_lexeme_id IS DISTINCT FROM affected.id
    GROUP BY affected.id
  )
  SELECT calculated.id, calculated.ready_count, calculated.candidate_count, calculated.display_root
  FROM calculated;
$function$
