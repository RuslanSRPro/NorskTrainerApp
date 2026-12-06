-- live definition (pg_get_functiondef), overloads: 1

-- args: p_id uuid
CREATE OR REPLACE FUNCTION private.d10_identity_has_own_record_v2(p_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
 SELECT cardinality(private.d10_identity_own_records_v2(p_id))>0 OR EXISTS(
  SELECT 1 FROM public.lexemes l CROSS JOIN LATERAL jsonb_each(coalesce(l.verification_evidence,'{}')) e
  WHERE l.id=p_id AND e.key IN ('Ordbokene','NAOB','Lexin','Wiktionary')
  AND coalesce(e.value->>'found','false')='true'
  AND (coalesce(e.value->>'registered_entry',e.value->'evidence'->>'registered_entry','false')='true'
   OR(coalesce(e.value->>'whole_unit_match',e.value->'evidence'->>'whole_unit_match','false')='true'
      AND e.value->'evidence'->>'original_quality' IN ('learner_dictionary','structured_entry_match')))
  AND coalesce(e.value->'evidence'->>'pos_match',e.value->>'pos_match')='match');
$function$
