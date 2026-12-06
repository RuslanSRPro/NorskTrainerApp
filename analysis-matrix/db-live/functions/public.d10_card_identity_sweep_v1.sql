-- live definition (pg_get_functiondef), overloads: 1

-- args: p_ids uuid[], p_job_id uuid, p_dry_run boolean
CREATE OR REPLACE FUNCTION public.d10_card_identity_sweep_v1(p_ids uuid[], p_job_id uuid DEFAULT NULL::uuid, p_dry_run boolean DEFAULT true)
 RETURNS TABLE(action text, rule text, hidden_lemma text, hidden_pos text, hidden_id uuid, main_lemma text, main_pos text, main_id uuid, detail text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE c record; proof jsonb; res jsonb; k record; v_swap uuid;
BEGIN
  IF p_ids IS NULL OR cardinality(p_ids) = 0 THEN RETURN; END IF;
  FOR c IN SELECT * FROM private.d10_card_identity_candidates_v1(p_ids) LOOP
    proof := private.d10_card_identity_proof_v1(c.alias_id, c.main_id);
    -- C-1123-46: not proven in this direction -> ask the other way round (the rules decide which card is the form)
    IF NOT coalesce((proof ->> 'ok')::boolean, false) THEN
      proof := private.d10_card_identity_proof_v1(c.main_id, c.alias_id);
      IF coalesce((proof ->> 'ok')::boolean, false) THEN
        v_swap := c.alias_id; c.alias_id := c.main_id; c.main_id := v_swap;
      END IF;
    END IF;
    CONTINUE WHEN NOT coalesce((proof ->> 'ok')::boolean, false);
    IF p_dry_run THEN
      res := jsonb_build_object('action', 'would_hide');
    ELSE
      res := public.d10_hide_identity_card_v1(c.alias_id, c.main_id, p_job_id);
    END IF;
    RETURN QUERY SELECT res ->> 'action', proof ->> 'rule', a.lemma, a.pos, a.id, m.lemma, m.pos, m.id,
      coalesce(proof ->> 'proof', '') || coalesce(' / ' || (res ->> 'reason'), '')
      || CASE WHEN proof ->> 'checked' = 'false' THEN ' / never checked by Ordbokene' ELSE '' END
    FROM public.lexemes a, public.lexemes m WHERE a.id = c.alias_id AND m.id = c.main_id;
  END LOOP;
  -- restore: hidden by this mechanism, linked to (or the same lemma as) the swept cards
  FOR k IN SELECT DISTINCT ON (l.hidden_lexeme_id) l.hidden_lexeme_id, l.visible_lexeme_id
           FROM private.d10_lexeme_merge_links_v1 l JOIN public.lexemes h ON h.id = l.hidden_lexeme_id
           WHERE l.state = 'hidden' AND l.reason = 'confirmed_unit_duplicate' AND l.evidence ->> 'mechanism' = 'd10_card_identity_v1'
             AND (l.visible_lexeme_id = ANY (p_ids) OR l.hidden_lexeme_id = ANY (p_ids)
                  OR lower(btrim(h.lemma)) IN (SELECT lower(btrim(x.lemma)) FROM public.lexemes x WHERE x.id = ANY (p_ids)))
           ORDER BY l.hidden_lexeme_id, l.id DESC LOOP
    proof := private.d10_card_identity_proof_v1(k.hidden_lexeme_id, k.visible_lexeme_id);
    CONTINUE WHEN coalesce((proof ->> 'ok')::boolean, false);
    IF p_dry_run THEN res := jsonb_build_object('action', 'would_restore');
    ELSE res := public.d10_restore_identity_card_v1(k.hidden_lexeme_id, p_job_id); END IF;
    RETURN QUERY SELECT res ->> 'action', NULL::text, h.lemma, h.pos, h.id, m.lemma, m.pos, m.id, proof ->> 'reason'
    FROM public.lexemes h, public.lexemes m WHERE h.id = k.hidden_lexeme_id AND m.id = k.visible_lexeme_id;
  END LOOP;
END $function$
