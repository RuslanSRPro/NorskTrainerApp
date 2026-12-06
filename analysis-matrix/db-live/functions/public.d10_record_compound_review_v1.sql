-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_id uuid, p_reason text, p_candidates jsonb
CREATE OR REPLACE FUNCTION public.d10_record_compound_review_v1(p_lexeme_id uuid, p_reason text, p_candidates jsonb)
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  INSERT INTO private.d10_compound_review_v1 (lexeme_id, reason, candidates, recorded_at)
  VALUES (p_lexeme_id, left(p_reason, 200), coalesce(p_candidates, '[]'::jsonb), now())
  ON CONFLICT (lexeme_id) DO UPDATE
    SET reason = excluded.reason, candidates = excluded.candidates, recorded_at = excluded.recorded_at;
$function$
