-- live definition (pg_get_functiondef), overloads: 1

-- args: p_normalized text, p_surface_candidates jsonb, p_release_code text
CREATE OR REPLACE FUNCTION public.resolve_token_grammar_lexical_classes_v2(p_normalized text, p_surface_candidates jsonb DEFAULT '[]'::jsonb, p_release_code text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
AS $function$
  SELECT coalesce(
    jsonb_agg(
      jsonb_build_object(
        'class_id',x.class_id,
        'class_code',x.class_code,
        'class_type',x.class_type,
        'class_version',x.class_version,
        'applicable_pos',x.applicable_pos,

        'member_id',x.member_id,
        'member_lexeme_id',x.member_lexeme_id,
        'lemma',x.member_lemma,
        'normalized_lemma',x.member_normalized_lemma,
        'grammar_pos',x.grammar_pos,

        'matched_by',x.matched_by,
        'match_priority',x.match_priority,
        'derived_surface_candidate_ids',
          x.derived_surface_candidate_ids,

        'membership_type',x.membership_type,
        'membership_source',x.membership_source,
        'confidence',x.confidence,
        'evidence',x.evidence,
        'relevance_sources',x.relevance_sources
      )
      ORDER BY
        x.match_priority DESC,
        x.confidence DESC,
        x.class_code,
        x.grammar_pos
    ),
    '[]'::jsonb
  )
  FROM public.resolve_grammar_lexical_classes_v2(
    p_normalized,
    p_surface_candidates,
    p_release_code
  ) x;
$function$
