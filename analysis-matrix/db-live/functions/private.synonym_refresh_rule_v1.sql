-- live definition (pg_get_functiondef), overloads: 1

-- args: p_candidate uuid
CREATE OR REPLACE FUNCTION private.synonym_refresh_rule_v1(p_candidate uuid)
 RETURNS TABLE(status text, reason text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  WITH c AS (SELECT * FROM public.synonym_candidate_queue WHERE id = p_candidate),
  x AS (
    SELECT c.dispatch_status,
      EXISTS (SELECT 1 FROM public.synonym_pair_v1 p WHERE p.candidate_id = c.id AND p.status <> 'superseded') AS live_pairs,
      CASE WHEN c.target_kind = 'expression'
        THEN EXISTS (SELECT 1 FROM public.expression_catalog e WHERE e.normalized_key = lower(btrim(c.target_text)))
        ELSE EXISTS (SELECT 1 FROM public.lexemes l WHERE lower(btrim(l.lemma)) = lower(btrim(c.target_text))) END AS target_exists,
      CASE WHEN c.target_kind = 'expression'
        THEN coalesce((SELECT bool_or(private.synonym_card_ready_v1('expression', e.id)) FROM public.expression_catalog e
                       WHERE e.normalized_key = lower(btrim(c.target_text))), false)
        ELSE coalesce((SELECT bool_or(private.synonym_card_ready_v1('lexeme', l.id)) FROM public.lexemes l
                       WHERE lower(btrim(l.lemma)) = lower(btrim(c.target_text))), false) END AS target_ready,
      coalesce(c.verification_evidence->'stage_a'->>'reason', c.verification_evidence->>'rejected_reason') AS reject_reason
    FROM c
  )
  SELECT CASE
      WHEN x.live_pairs THEN 'pending'
      WHEN x.dispatch_status = 'deferred_depth' THEN 'skipped'
      WHEN x.dispatch_status = 'not_dispatchable' AND x.target_ready THEN 'pending'
      WHEN x.dispatch_status = 'not_dispatchable' THEN 'skipped'
      ELSE 'pending' END,
    CASE
      WHEN x.live_pairs THEN NULL
      WHEN x.dispatch_status = 'deferred_depth' THEN 'not_dispatched_by_rule:next_generation'
      WHEN x.dispatch_status = 'not_dispatchable' AND x.target_ready THEN NULL
      WHEN x.dispatch_status = 'not_dispatchable' AND NOT x.target_exists
           AND x.reject_reason IN ('resolver_word_not_in_ordbokene', 'naob_explanation') THEN 'not_dispatched_by_rule:rejected_final'
      WHEN x.dispatch_status = 'not_dispatchable' THEN 'waiting_target_ready'
      ELSE NULL END
  FROM x
  UNION ALL
  SELECT 'pending', NULL WHERE NOT EXISTS (SELECT 1 FROM c);
$function$
