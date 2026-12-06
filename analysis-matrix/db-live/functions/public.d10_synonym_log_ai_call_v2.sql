-- live definition (pg_get_functiondef), overloads: 1

-- args: p_call jsonb, p_rows jsonb
CREATE OR REPLACE FUNCTION public.d10_synonym_log_ai_call_v2(p_call jsonb, p_rows jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE v_call uuid;
BEGIN
  INSERT INTO public.synonym_verifier_calls_v1 (reason, job_id, model, pairs, decided, ok, prompt_tokens,
    output_tokens, duration_ms, error, prompt_version)
  VALUES (p_call->>'reason', nullif(p_call->>'job_id', '')::uuid, p_call->>'model',
    coalesce((p_call->>'pairs')::integer, 0), coalesce((p_call->>'decided')::integer, 0),
    coalesce((p_call->>'ok')::boolean, false), (p_call->>'prompt_tokens')::integer,
    (p_call->>'output_tokens')::integer, (p_call->>'duration_ms')::integer, left(p_call->>'error', 500),
    p_call->>'prompt_version')
  RETURNING id INTO v_call;
  INSERT INTO public.synonym_verifier_log_v1 (call_id, pair_id, content_key, model, prompt_version, verifier_version,
    source_lemma, naob_meaning, target_lemma, target_definitions, matched_definition, matched_text, pattern,
    ai_decision, final_decision, guard, confidence, reason, example_nb, applied, error, input_snapshot, input_hash, substitution_forward, substitution_reverse, same_construction)
  SELECT v_call, (r->>'pair_id')::uuid, r->>'content_key', p_call->>'model', p_call->>'prompt_version',
    coalesce(r->>'verifier_version', 'ai:synonym_pair_' || (p_call->>'prompt_version') || ':' || (p_call->>'model')),
    r->'snapshot'->'source'->>'lemma', r->'snapshot'->'source'->>'definition_nb',
    r->'snapshot'->'target'->>'lemma', r->'snapshot'->'target'->'definitions_nb',
    (r->>'matched_definition')::integer, r->>'matched_text', r->>'pattern',
    r->>'ai_decision', r->>'final_decision', r->>'guard', (r->>'confidence')::numeric,
    left(r->>'reason', 500), left(r->>'example_nb', 300), (r->>'applied')::boolean, left(r->>'error', 500), r->'snapshot', r->>'content_key',
    (r->>'substitution_forward')::boolean, (r->>'substitution_reverse')::boolean, (r->>'same_construction')::boolean
  FROM jsonb_array_elements(coalesce(p_rows, '[]'::jsonb)) r
  WHERE EXISTS (SELECT 1 FROM public.synonym_pair_v1 p WHERE p.id = (r->>'pair_id')::uuid);
  RETURN v_call;
END
$function$
