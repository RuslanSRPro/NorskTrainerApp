-- live definition (pg_get_functiondef), overloads: 1

-- args: p_id uuid
CREATE OR REPLACE FUNCTION private.d10_catalog_registered_anchor_v2(p_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
 SELECT EXISTS(SELECT 1 FROM public.expression_catalog e JOIN public.verification_stars_v1 s
   ON (s.entity_type='expression' AND s.entity_id=e.id OR s.entity_type='lexeme' AND s.entity_id=e.lexeme_id)
  CROSS JOIN LATERAL jsonb_each_text(coalesce(s.rating->'sources','{}')) q
  WHERE e.lexeme_id=p_id AND q.key IN ('ordbokene','naob','lexin','wiktionary')
   AND q.value IN ('article','record','entry','learner_entry'));
$function$
