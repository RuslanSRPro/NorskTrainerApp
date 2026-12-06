-- live definition (pg_get_functiondef), overloads: 1

-- args: p_call jsonb
CREATE OR REPLACE FUNCTION public.d10_synonym_log_ai_call_v1(p_call jsonb)
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  INSERT INTO public.synonym_verifier_calls_v1 (reason, job_id, model, pairs, decided, ok, prompt_tokens,
    output_tokens, duration_ms, error)
  VALUES (p_call->>'reason', nullif(p_call->>'job_id', '')::uuid, p_call->>'model',
    coalesce((p_call->>'pairs')::integer, 0), coalesce((p_call->>'decided')::integer, 0),
    coalesce((p_call->>'ok')::boolean, false), (p_call->>'prompt_tokens')::integer,
    (p_call->>'output_tokens')::integer, (p_call->>'duration_ms')::integer, left(p_call->>'error', 500));
$function$
