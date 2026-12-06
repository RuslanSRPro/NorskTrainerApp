-- live definition (pg_get_functiondef), overloads: 1

-- args: p_ids uuid[]
CREATE OR REPLACE FUNCTION private.d10_card_identity_candidates_v1(p_ids uuid[])
 RETURNS TABLE(alias_id uuid, main_id uuid)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
 WITH me AS MATERIALIZED(SELECT k.* FROM private.d10_identity_keys_v2 k WHERE k.lexeme_id=ANY(p_ids)),
 pairs AS(
 SELECT x.lexeme_id a,y.lexeme_id b FROM me x JOIN private.d10_identity_keys_v2 y ON y.kind=x.kind AND y.value=x.value AND y.lexeme_id<>x.lexeme_id
  WHERE x.kind IN ('lemma','expr','spelling','tail')
 UNION SELECT x.lexeme_id,y.lexeme_id FROM me x JOIN private.d10_identity_keys_v2 y ON x.kind='lemma' AND y.kind='form' AND x.value=y.value AND x.lexeme_id<>y.lexeme_id
 UNION SELECT x.lexeme_id,y.lexeme_id FROM me x JOIN private.d10_identity_keys_v2 y ON x.kind='form' AND y.kind='lemma' AND x.value=y.value AND x.lexeme_id<>y.lexeme_id),
 uniq AS(SELECT DISTINCT least(a::text,b::text)::uuid a,greatest(a::text,b::text)::uuid b FROM pairs)
 SELECT CASE WHEN private.d10_card_better_main_v1(a,b) THEN b ELSE a END,
        CASE WHEN private.d10_card_better_main_v1(a,b) THEN a ELSE b END FROM uniq;
$function$
