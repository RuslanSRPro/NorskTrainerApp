-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_id uuid, p_reason text, p_detail jsonb
CREATE OR REPLACE FUNCTION public.d10_record_lexin_r9_review_v1(p_lexeme_id uuid, p_reason text, p_detail jsonb DEFAULT '{}'::jsonb)
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  INSERT INTO private.d10_lexin_r9_review_v1 (lexeme_id, reason, detail, recorded_at)
  VALUES (p_lexeme_id, left(coalesce(p_reason, 'unknown'), 200), coalesce(p_detail, '{}'::jsonb), now())
  ON CONFLICT (lexeme_id) DO UPDATE
    SET reason = excluded.reason, detail = excluded.detail, recorded_at = excluded.recorded_at;
$function$
