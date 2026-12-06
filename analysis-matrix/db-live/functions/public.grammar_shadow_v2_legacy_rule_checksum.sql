-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.grammar_shadow_v2_legacy_rule_checksum()
 RETURNS text
 LANGUAGE sql
 STABLE
AS $function$
  SELECT md5(
    coalesce(
      string_agg(
        r.code
        || ':'
        || r.version::text
        || ':'
        || r.pattern_type,
        '|'
        ORDER BY r.code
      ),
      ''
    )
  )
  FROM public.grammar_rules r
  WHERE r.is_active;
$function$
