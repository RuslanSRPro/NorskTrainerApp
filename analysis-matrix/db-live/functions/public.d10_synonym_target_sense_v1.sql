-- live definition (pg_get_functiondef), overloads: 1

-- args: p_evidence jsonb, p_snapshot jsonb
CREATE OR REPLACE FUNCTION public.d10_synonym_target_sense_v1(p_evidence jsonb, p_snapshot jsonb)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
  SELECT nullif(btrim(coalesce(
    p_evidence->>'matched_text',
    CASE WHEN p_evidence->>'matched_definition' ~ '^\\d+$'
         THEN p_snapshot->'target'->'definitions_nb'->>((p_evidence->>'matched_definition')::int)
         WHEN p_evidence->>'matched_definition' ~ '^-\\d+$' THEN NULL
         ELSE p_evidence->>'matched_definition' END)), '');
$function$
