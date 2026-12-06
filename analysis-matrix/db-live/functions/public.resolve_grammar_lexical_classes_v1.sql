-- live definition (pg_get_functiondef), overloads: 1

-- args: p_normalized text, p_surface_candidates jsonb, p_release_code text
CREATE OR REPLACE FUNCTION public.resolve_grammar_lexical_classes_v1(p_normalized text, p_surface_candidates jsonb DEFAULT '[]'::jsonb, p_release_code text DEFAULT NULL::text)
 RETURNS TABLE(class_id uuid, class_code text, class_type text, class_version integer, applicable_pos text[], member_id uuid, member_lexeme_id uuid, member_lemma text, member_normalized_lemma text, grammar_pos text, matched_by text, match_priority integer, derived_surface_candidate_ids jsonb, membership_type text, membership_source text, confidence numeric, evidence jsonb, relevance_sources text[])
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
  v_normalized text;
  v_release_id uuid;
BEGIN
  IF p_surface_candidates IS NULL
     OR jsonb_typeof(p_surface_candidates)<>'array'
  THEN
    RAISE EXCEPTION
      'p_surface_candidates must be a JSON array';
  END IF;

  v_normalized :=
    public.normalize_surface_form(
      coalesce(p_normalized,'')
    );

  IF nullif(v_normalized,'') IS NULL THEN
    RETURN;
  END IF;

  IF p_release_code IS NOT NULL THEN
    SELECT id
    INTO v_release_id
    FROM public.grammar_runtime_releases
    WHERE code=p_release_code;

    IF v_release_id IS NULL THEN
      RAISE EXCEPTION
        'Runtime release % not found',
        p_release_code;
    END IF;
  END IF;

  RETURN QUERY
  WITH candidate_lexemes AS (
    SELECT DISTINCT
      c->>'lexeme_id' AS lexeme_id_text,
      c->>'candidate_id' AS candidate_id
    FROM jsonb_array_elements(p_surface_candidates) c
    WHERE nullif(c->>'lexeme_id','') IS NOT NULL
  ),

  relevant_classes AS (
    -- No release filter: all active classes are eligible.
    SELECT
      lc.id,
      lc.code,
      ARRAY['unscoped']::text[] AS relevance_sources
    FROM public.grammar_lexical_classes lc
    WHERE p_release_code IS NULL
      AND lc.is_active

    UNION ALL

    -- Release filter: only referenced classes are eligible.
    SELECT
      lc.id,
      lc.code,
      rc.relevance_sources
    FROM public.runtime_release_lexical_class_codes_v1(
      p_release_code
    ) rc
    JOIN public.grammar_lexical_classes lc
      ON lc.code=rc.class_code
     AND lc.is_active
    WHERE p_release_code IS NOT NULL
  ),

  raw_matches AS (
    SELECT
      lc.id AS class_id,
      lc.code AS class_code,
      lc.class_type,
      lc.version AS class_version,
      lc.applicable_pos,

      m.id AS member_id,
      m.lexeme_id AS member_lexeme_id,
      coalesce(m.lemma,m.normalized_lemma) AS member_lemma,
      m.normalized_lemma AS member_normalized_lemma,
      m.pos AS grammar_pos,

      CASE
        WHEN m.lexeme_id IS NOT NULL
         AND EXISTS (
           SELECT 1
           FROM candidate_lexemes cx
           WHERE cx.lexeme_id_text=m.lexeme_id::text
         )
        THEN 'lexeme_id'
        ELSE 'normalized_lemma'
      END AS matched_by,

      CASE
        WHEN m.lexeme_id IS NOT NULL
         AND EXISTS (
           SELECT 1
           FROM candidate_lexemes cx
           WHERE cx.lexeme_id_text=m.lexeme_id::text
         )
        THEN 100
        ELSE 80
      END AS match_priority,

      CASE
        WHEN m.lexeme_id IS NOT NULL THEN
          coalesce(
            (
              SELECT jsonb_agg(cx.candidate_id ORDER BY cx.candidate_id)
              FROM candidate_lexemes cx
              WHERE cx.lexeme_id_text=m.lexeme_id::text
            ),
            '[]'::jsonb
          )
        ELSE
          '[]'::jsonb
      END AS derived_surface_candidate_ids,

      m.membership_type,
      m.source AS membership_source,
      m.confidence,
      m.evidence,
      rc.relevance_sources

    FROM relevant_classes rc
    JOIN public.grammar_lexical_classes lc
      ON lc.id=rc.id
    JOIN public.grammar_lexical_class_members m
      ON m.class_id=lc.id
     AND m.is_active

    WHERE
      (
        m.lexeme_id IS NOT NULL
        AND EXISTS (
          SELECT 1
          FROM candidate_lexemes cx
          WHERE cx.lexeme_id_text=m.lexeme_id::text
        )
      )
      OR
      (
        m.normalized_lemma IS NOT NULL
        AND m.normalized_lemma=v_normalized
      )
  ),

  ranked AS (
    SELECT
      rm.*,
      row_number() OVER (
        PARTITION BY
          rm.class_id,
          coalesce(rm.grammar_pos,'')
        ORDER BY
          rm.match_priority DESC,
          rm.confidence DESC,
          rm.member_id
      ) AS rn
    FROM raw_matches rm
  )

  SELECT
    r.class_id,
    r.class_code,
    r.class_type,
    r.class_version,
    r.applicable_pos,

    r.member_id,
    r.member_lexeme_id,
    r.member_lemma,
    r.member_normalized_lemma,
    r.grammar_pos,

    r.matched_by,
    r.match_priority,
    r.derived_surface_candidate_ids,

    r.membership_type,
    r.membership_source,
    r.confidence,
    r.evidence,
    r.relevance_sources

  FROM ranked r
  WHERE r.rn=1
  ORDER BY
    r.match_priority DESC,
    r.confidence DESC,
    r.class_code,
    r.grammar_pos NULLS LAST;
END;
$function$
