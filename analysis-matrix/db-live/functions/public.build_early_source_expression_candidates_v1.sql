-- live definition (pg_get_functiondef), overloads: 1

-- args: p_tokens jsonb
CREATE OR REPLACE FUNCTION public.build_early_source_expression_candidates_v1(p_tokens jsonb)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
WITH toks AS (
  SELECT (t.value->>'token_index')::int AS token_index,
         t.value->>'canonical_token_id' AS canonical_token_id,
         lower(coalesce(t.value->>'normalized',t.value->>'surface')) AS normalized_surface
  FROM jsonb_array_elements(coalesce(p_tokens,'[]'::jsonb)) AS t(value)
  WHERE t.value->>'canonical_token_id' IS NOT NULL
), adjacent AS (
  SELECT a.token_index AS start_token_index,
         b.token_index AS end_token_index,
         a.canonical_token_id AS start_canonical_token_id,
         b.canonical_token_id AS end_canonical_token_id,
         a.normalized_surface || ' ' || b.normalized_surface AS normalized_expression
  FROM toks a
  JOIN toks b ON b.token_index=a.token_index+1
), matches AS (
  SELECT a.*,l.id AS source_lexeme_id,l.lemma AS source_lemma,
         l.verification_status AS source_verification_status
  FROM adjacent a
  JOIN public.lexemes l ON l.lemma=a.normalized_expression
    AND l.pos='expression'
    AND l.dictionary_status='active'
    AND l.verification_status='multi_source'
    AND l.source_verified ILIKE '%Ordbokene%'
)
SELECT jsonb_build_object(
  'version','early-source-expression-candidates-v1',
  'status','candidate_only',
  'candidates',coalesce(jsonb_agg(jsonb_build_object(
    'status','candidate',
    'reason_code','source_verified_expression_surface_match',
    'source_lexeme_id',source_lexeme_id,
    'source_lemma',source_lemma,
    'source_verification_status',source_verification_status,
    'normalized_expression',normalized_expression,
    'start_token_index',start_token_index,
    'end_token_index',end_token_index,
    'canonical_token_ids',jsonb_build_array(start_canonical_token_id,end_canonical_token_id)
  ) ORDER BY start_token_index,source_lexeme_id),'[]'::jsonb),
  'resolved_function_count',0
)
FROM matches;
$function$
