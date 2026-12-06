-- live definition (pg_get_functiondef), overloads: 1

-- args: a uuid, b uuid
CREATE OR REPLACE FUNCTION private.d10_card_better_main_v1(a uuid, b uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  SELECT (private.d10_card_evidence_score_v1(a), private.d10_card_repetitions_v1(a), -extract(epoch FROM la.created_at), la.id::text)
       > (private.d10_card_evidence_score_v1(b), private.d10_card_repetitions_v1(b), -extract(epoch FROM lb.created_at), lb.id::text)
  FROM public.lexemes la, public.lexemes lb WHERE la.id = a AND lb.id = b
$function$
