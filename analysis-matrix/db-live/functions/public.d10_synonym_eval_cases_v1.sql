-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.d10_synonym_eval_cases_v1()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  SELECT coalesce(jsonb_agg(jsonb_build_object('case_id', c.case_id, 'label', c.label, 'expected', c.expected,
    'source_lemma', c.source_lemma, 'target_lemma', c.target_lemma, 'found', p.id IS NOT NULL, 'pair_id', p.id,
    'snapshot', p.snapshot,
    'target_senses', CASE WHEN p.target_article_key ~ '^[0-9]+$' THEN private.synonym_target_senses_v1(p.target_article_key::bigint, p.snapshot->'target'->'definitions_nb') ELSE '[]'::jsonb END,
    'current', jsonb_build_object('decision', p.decision, 'published', p.published, 'verifier', p.verifier_version,
      'ai_decision', p.verification_evidence->>'ai_decision', 'matched_text', p.verification_evidence->>'matched_text',
      'fwd', p.verification_evidence->'substitution_forward', 'rev', p.verification_evidence->'substitution_reverse',
      'source_fit', (SELECT jsonb_build_object('fit', f.fit, 'uk', f.chosen_uk, 'en', f.chosen_en) FROM private.synonym_sense_fit_v1 f WHERE f.fit_key = p.verification_evidence->>'source_fit_key'),
      'target_fit', (SELECT jsonb_build_object('fit', f.fit, 'uk', f.chosen_uk, 'en', f.chosen_en) FROM private.synonym_sense_fit_v1 f WHERE f.fit_key = p.verification_evidence->>'target_fit_key')),
    'source_card', CASE WHEN p.id IS NOT NULL THEN jsonb_build_object('lemma', p.snapshot->'source'->>'lemma', 'pos', p.snapshot->'source'->>'part_of_speech',
      'sense', coalesce(nullif(btrim(p.snapshot->'source'->'sense_context'->>'focus_gloss'), ''), p.snapshot->'source'->>'definition_nb'),
      'contexts', coalesce(p.snapshot->'source'->'sense_context'->'group_definitions', '[]'::jsonb),
      'tr', private.synonym_card_translations_v1(p.source_entity_type, p.source_entity_id)) END,
    'target_card', CASE WHEN p.id IS NOT NULL THEN jsonb_build_object('lemma', p.snapshot->'target'->>'lemma', 'pos', p.snapshot->'target'->>'part_of_speech',
      'tr', private.synonym_card_translations_v1(p.target_entity_type, p.target_entity_id)) END)
    ORDER BY c.case_id), '[]'::jsonb)
  FROM private.synonym_eval_case_v1 c
  LEFT JOIN LATERAL (SELECT q.* FROM public.synonym_pair_v1 q
    WHERE q.snapshot->'source'->>'lemma' = c.source_lemma AND q.snapshot->'target'->>'lemma' = c.target_lemma
      AND q.status IN ('done', 'queued', 'retry_wait', 'needs_manual_review') AND q.decision IS NOT NULL
    ORDER BY (q.status = 'done') DESC, q.verified_at DESC NULLS LAST LIMIT 1) p ON true;
$function$
