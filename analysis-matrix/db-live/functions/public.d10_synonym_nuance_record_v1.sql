-- live definition (pg_get_functiondef), overloads: 1

-- args: p_pair_id uuid, p_lease_token uuid, p_snapshot_hash text, p_kind text, p_register_source text, p_register_target text, p_answer jsonb, p_model text, p_prompt_version text
CREATE OR REPLACE FUNCTION public.d10_synonym_nuance_record_v1(p_pair_id uuid, p_lease_token uuid, p_snapshot_hash text, p_kind text, p_register_source text, p_register_target text, p_answer jsonb, p_model text, p_prompt_version text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE v_n integer;
BEGIN
  IF p_kind NOT IN ('style', 'meaning') THEN RETURN jsonb_build_object('applied', false, 'error', 'BAD_KIND'); END IF;
  UPDATE private.synonym_nuance_v1 n SET status = 'done', kind = p_kind, register_source = p_register_source,
    register_target = p_register_target, answer = coalesce(p_answer, '{}'::jsonb), model = p_model, prompt_version = p_prompt_version,
    lease_token = NULL, lease_until = NULL, decided_at = now()
  WHERE n.pair_id = p_pair_id AND n.status = 'leased' AND n.lease_token = p_lease_token AND n.lease_until >= now()
    AND n.snapshot_hash = p_snapshot_hash
    AND EXISTS (SELECT 1 FROM public.synonym_pair_v1 p WHERE p.id = p_pair_id AND p.snapshot_hash = p_snapshot_hash);
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN jsonb_build_object('applied', v_n = 1, 'error', CASE WHEN v_n = 0 THEN 'STALE_OR_NOT_LEASED' END);
END
$function$
