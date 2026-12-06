-- live definition (pg_get_functiondef), overloads: 1

-- args: p_limit integer, p_scope text
CREATE OR REPLACE FUNCTION public.d10_synonym_shadow_cases_v2(p_limit integer, p_scope text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  SELECT coalesce(jsonb_agg(jsonb_build_object('case_id', p.id::text, 'pair_id', p.id, 'snapshot_hash', p.snapshot_hash,
    'snapshot', p.snapshot, 'found', true,
    'target_groups', private.synonym_target_sense_groups_v1(p.target_article_key::bigint, p.snapshot->'target'->'definitions_nb'),
    'current', jsonb_build_object('decision', p.decision, 'published', p.published),
    'source_card', jsonb_build_object('lemma', p.snapshot->'source'->>'lemma', 'pos', p.snapshot->'source'->>'part_of_speech',
      'sense', coalesce(nullif(btrim(p.snapshot->'source'->'sense_context'->>'focus_gloss'), ''), p.snapshot->'source'->>'definition_nb'),
      'tr', private.synonym_card_all_translations_v1(p.source_entity_type, p.source_entity_id) - 'card'),
    'target_card', jsonb_build_object('lemma', p.snapshot->'target'->>'lemma', 'pos', p.snapshot->'target'->>'part_of_speech',
      'tr', private.synonym_card_all_translations_v1(p.target_entity_type, p.target_entity_id) - 'card'))
    ORDER BY p.verified_at DESC NULLS LAST), '[]'::jsonb)
  FROM (
    SELECT q.* FROM public.synonym_pair_v1 q
    WHERE q.status = 'done' AND q.decision IS NOT NULL AND q.target_article_key ~ '^[0-9]+$'
      AND CASE WHEN p_scope = 'published' THEN q.published
               ELSE EXISTS (SELECT 1 FROM public.synonym_candidate_queue c WHERE c.id = q.candidate_id
                              AND (c.verification_evidence ? 'analysis_at')
                              AND (c.verification_evidence->>'analysis_at')::timestamptz > now() - interval '7 days') END
      AND NOT EXISTS (SELECT 1 FROM private.synonym_shadow_result_v1 r
                      WHERE r.pair_id = q.id AND r.stage = 'relation' AND r.snapshot_hash IS NOT DISTINCT FROM q.snapshot_hash)
    ORDER BY q.verified_at DESC NULLS LAST
    LIMIT greatest(1, least(coalesce(p_limit, 20), 30))) p;
$function$
