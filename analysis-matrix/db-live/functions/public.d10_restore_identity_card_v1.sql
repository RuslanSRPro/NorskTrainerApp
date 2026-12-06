-- live definition (pg_get_functiondef), overloads: 1

-- args: p_alias uuid, p_job_id uuid
CREATE OR REPLACE FUNCTION public.d10_restore_identity_card_v1(p_alias uuid, p_job_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE k private.d10_lexeme_merge_links_v1%rowtype; proof jsonb;
BEGIN
  PERFORM pg_advisory_xact_lock(20261123, 1);
  SELECT * INTO k FROM private.d10_lexeme_merge_links_v1
  WHERE hidden_lexeme_id = p_alias AND state = 'hidden' AND reason = 'confirmed_unit_duplicate'
    AND evidence ->> 'mechanism' = 'd10_card_identity_v1' ORDER BY id DESC LIMIT 1;
  IF k.id IS NULL THEN RETURN jsonb_build_object('ok', true, 'action', 'not_hidden_by_identity'); END IF;
  -- the proof is checked as if the card were visible
  proof := private.d10_card_identity_proof_v1(p_alias, k.visible_lexeme_id);
  IF coalesce((proof ->> 'ok')::boolean, false) THEN RETURN jsonb_build_object('ok', true, 'action', 'still_hidden'); END IF;
  UPDATE private.d10_lexeme_merge_links_v1 SET state = 'restored', restored_at = now(), restored_job_id = p_job_id,
    evidence = evidence || jsonb_build_object('restore_reason', proof ->> 'reason')
  WHERE id = k.id;
  UPDATE public.lexemes SET dictionary_status = coalesce(k.previous_dictionary_status, 'active'),
    is_learning_lexeme = coalesce((k.evidence ->> 'previous_is_learning_lexeme')::boolean, true),
    dictionary_exclusion_reason = k.previous_exclusion_reason, updated_at = now()
  WHERE id = p_alias;
  RETURN jsonb_build_object('ok', true, 'action', 'restored', 'id', p_alias, 'reason', proof ->> 'reason');
END $function$
