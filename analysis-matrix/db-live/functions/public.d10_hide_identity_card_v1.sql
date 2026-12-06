-- live definition (pg_get_functiondef), overloads: 1

-- args: p_alias uuid, p_main uuid, p_job_id uuid
CREATE OR REPLACE FUNCTION public.d10_hide_identity_card_v1(p_alias uuid, p_main uuid, p_job_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE v_main uuid; a public.lexemes%rowtype; proof jsonb; r record;
BEGIN
  PERFORM pg_advisory_xact_lock(20261123, 1);   -- same lock as d10_hide_confirmed_duplicate_v1
  v_main := private.d10_canonical_card_id_v1(p_main);
  IF private.d10_canonical_card_id_v1(p_alias) <> p_alias THEN
    RETURN jsonb_build_object('ok', true, 'action', 'already_hidden');
  END IF;
  PERFORM 1 FROM public.lexemes WHERE id IN (p_alias, v_main) ORDER BY id FOR UPDATE;
  proof := private.d10_card_identity_proof_v1(p_alias, v_main);
  IF NOT coalesce((proof ->> 'ok')::boolean, false) THEN
    RETURN jsonb_build_object('ok', false, 'action', 'kept', 'reason', proof ->> 'reason');
  END IF;
  SELECT * INTO a FROM public.lexemes WHERE id = p_alias;
  INSERT INTO private.d10_duplicate_policy_backup_v1(key,payload)
  VALUES('identity7:content:'||p_alias||':'||coalesce(p_job_id::text,'manual'),private.d10_duplicate_content_inventory_v2(p_alias))
  ON CONFLICT(key) DO NOTHING;
  proof:=proof||jsonb_build_object('content_review','requires_current_basis_review','identity_version','C-1129-v2');

  INSERT INTO private.d10_duplicate_policy_backup_v1(key, payload)
  SELECT 'identity:lexeme:' || l.id, to_jsonb(l) FROM public.lexemes l WHERE l.id IN (p_alias, v_main)
  ON CONFLICT (key) DO NOTHING;
  INSERT INTO private.d10_duplicate_policy_backup_v1(key, payload)
  SELECT 'identity:progress:' || p.id, to_jsonb(p) FROM public.learning_progress p WHERE p.lexeme_id IN (p_alias, v_main)
  ON CONFLICT (key) DO NOTHING;
  INSERT INTO private.d10_duplicate_policy_backup_v1(key, payload)
  SELECT 'identity:review:' || x.id, to_jsonb(x) FROM public.reviews x WHERE x.lexeme_id = p_alias
  ON CONFLICT (key) DO NOTHING;
  -- progress of the same user on both cards: the row with more repetitions stays on the main card
  FOR r IN SELECT pa.id aid, pm.id mid, coalesce(pa.repetitions, 0) ar, coalesce(pm.repetitions, 0) mr
           FROM public.learning_progress pa JOIN public.learning_progress pm ON pm.user_id = pa.user_id
           WHERE pa.lexeme_id = p_alias AND pm.lexeme_id = v_main LOOP
    IF r.ar > r.mr THEN
      DELETE FROM public.learning_progress WHERE id = r.mid;
    ELSE
      DELETE FROM public.learning_progress WHERE id = r.aid;
    END IF;
  END LOOP;
  UPDATE public.learning_progress SET lexeme_id = v_main WHERE lexeme_id = p_alias;
  UPDATE public.reviews SET lexeme_id = v_main WHERE lexeme_id = p_alias;
  INSERT INTO private.d10_lexeme_merge_links_v1(hidden_lexeme_id, visible_lexeme_id, reason, job_id, state,
    previous_dictionary_status, previous_exclusion_reason, evidence)
  VALUES (p_alias, v_main, 'confirmed_unit_duplicate', p_job_id, 'hidden', a.dictionary_status, a.dictionary_exclusion_reason,
    proof || jsonb_build_object('mechanism', 'd10_card_identity_v1', 'previous_is_learning_lexeme', a.is_learning_lexeme,
      'automatic_delete', false));
  UPDATE private.d10_lexeme_merge_links_v1 SET visible_lexeme_id = v_main
  WHERE visible_lexeme_id = p_alias AND state = 'hidden' AND reason = 'confirmed_unit_duplicate';
  UPDATE public.lexemes SET dictionary_status = 'excluded', is_learning_lexeme = false,
    dictionary_exclusion_reason = 'd10_duplicate_of:' || v_main, updated_at = now()
  WHERE id = p_alias;
  RETURN jsonb_build_object('ok', true, 'action', 'hidden', 'hidden_id', p_alias, 'main_id', v_main,
    'rule', proof ->> 'rule', 'proof', proof ->> 'proof');
END $function$
