-- live definition (pg_get_functiondef), overloads: 1

-- args: p_alias uuid, p_main uuid
CREATE OR REPLACE FUNCTION private.d10_card_identity_proof_v1(p_alias uuid, p_main uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE a public.lexemes%rowtype; m public.lexemes%rowtype; aa bigint[]; ma bigint[]; last_action text;
  ka text; km text; fa text; fm text;
BEGIN
  SELECT * INTO a FROM public.lexemes WHERE id = p_alias;
  SELECT * INTO m FROM public.lexemes WHERE id = p_main;
  IF a.id IS NULL OR m.id IS NULL OR a.id = m.id THEN RETURN jsonb_build_object('ok', false, 'reason', 'missing_or_same'); END IF;
  IF coalesce(a.homograph_key, '') <> '' OR coalesce(m.homograph_key, '') <> '' THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'homograph_card_r8_r9');
  END IF;
  IF coalesce(m.dictionary_status, 'active') = 'excluded' THEN RETURN jsonb_build_object('ok', false, 'reason', 'main_hidden'); END IF;
  -- R1
  IF a.pos = 'expression' AND m.pos = 'expression' THEN
    IF private.d10_expression_identity_loose_v1(a.lemma) <> private.d10_expression_identity_loose_v1(m.lemma) THEN
      -- R1f: the same expression with the verb in another form ("bryr seg om" = "bry seg om"): the first word of the
      -- hidden one is a form of a verb card with its own article whose lemma is the first word of the main one, the
      -- rest is identical; never when that first word is a verb of its own ("sette på" is not "se på"); never when the
      -- hidden one has its own catalog entry ("vær så god" stays next to "være så god")
      ka := private.d10_expression_identity_loose_v1(a.lemma); km := private.d10_expression_identity_loose_v1(m.lemma);
      fa := split_part(ka, ' ', 1); fm := split_part(km, ' ', 1);
      IF ka LIKE '% %' AND km LIKE '% %' AND substr(ka, length(fa) + 1) = substr(km, length(fm) + 1) AND fa <> fm
         AND EXISTS (SELECT 1 FROM public.lexemes v WHERE lower(btrim(v.lemma)) = fm AND v.pos = 'verb'
                       AND coalesce(v.dictionary_status, 'active') <> 'excluded'
                       AND private.d10_identity_has_own_record_v2(v.id)
                       AND fa = ANY (private.d10_identity_forms_v2(v.id)))
         AND NOT EXISTS (SELECT 1 FROM public.lexemes w WHERE lower(btrim(w.lemma)) = fa AND w.pos = 'verb'
                       AND coalesce(w.dictionary_status, 'active') <> 'excluded'
                       AND private.d10_identity_has_own_record_v2(w.id))
         AND NOT private.d10_catalog_dictionary_entry_v1(a.id) /* C-1123-46 */
         AND private.d10_catalog_registered_anchor_v2(m.id) THEN
        RETURN jsonb_build_object('ok', true, 'rule', 'R1', 'proof', 'verb_form_in_expression', 'form', fa, 'lemma', fm);
      END IF;
      -- R1o (C-1123-32): the same entry with its alternatives in another order ("[rett|rank] som et lys" =
      -- "[rank|rett] som et lys"): exactly the same set of spellings. Both may have a catalog entry (the same entry
      -- written twice); the better card by evidence stays (orientation of the candidates).
      IF cardinality(private.d10_expression_spellings_loose_v1(a.lemma))>1 AND cardinality(private.d10_expression_spellings_loose_v1(m.lemma))>1
         AND (private.d10_identity_variant_info_v2(a.lemma)->>'complete')::boolean AND (private.d10_identity_variant_info_v2(m.lemma)->>'complete')::boolean
         AND (SELECT array_agg(x ORDER BY x) FROM unnest(private.d10_expression_spellings_loose_v1(a.lemma)) x)
           = (SELECT array_agg(x ORDER BY x) FROM unnest(private.d10_expression_spellings_loose_v1(m.lemma)) x) THEN
        RETURN jsonb_build_object('ok', true, 'rule', 'R1', 'proof', 'same_spellings_other_order');
      END IF;
      -- R1v (C-1123-31): the hidden one is one spelling of the main one's dictionary entry with alternatives
      -- ("bli skilt" of "[være|bli] skilt"); never when the hidden one has its own catalog entry (then it is an
      -- entry of its own in the dictionary and stays)
      IF (private.d10_identity_variant_info_v2(m.lemma)->>'complete')::boolean AND cardinality(private.d10_expression_spellings_loose_v1(m.lemma))>1 AND ka = ANY (private.d10_expression_spellings_loose_v1(m.lemma))
         AND NOT private.d10_catalog_dictionary_entry_v1(a.id) /* C-1123-46 */
         AND private.d10_catalog_registered_anchor_v2(m.id) THEN
        RETURN jsonb_build_object('ok', true, 'rule', 'R1', 'proof', 'spelling_of_entry_with_alternatives');
      END IF;
      -- R1a (C-1203-04): the same expression with / without a leading en|ei|et; the hidden one is the form WITHOUT
      -- the article, the main one has it and its own catalog row; the base has at least two words ("en gang"/"gang" never)
      IF km ~ '^(en|ei|et) ' AND regexp_replace(km, '^(en|ei|et) ', '') = ka AND ka LIKE '% %'
         AND EXISTS (SELECT 1 FROM public.expression_catalog e WHERE e.lexeme_id = m.id) THEN
        RETURN jsonb_build_object('ok', true, 'rule', 'R1', 'proof', 'leading_article');
      END IF;
      RETURN jsonb_build_object('ok', false, 'reason', 'expression_identity_differs');
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.expression_catalog e WHERE e.lexeme_id IN (a.id, m.id)) THEN
      RETURN jsonb_build_object('ok', false, 'reason', 'no_catalog_binding');
    END IF;
    RETURN jsonb_build_object('ok', true, 'rule', 'R1',
      'proof', CASE WHEN public.d10_expression_lemma_identity_v1(a.lemma) = public.d10_expression_lemma_identity_v1(m.lemma)
                    THEN 'same_expression_identity' ELSE 'optional_parentheses' END);
  END IF;
  IF a.pos = 'expression' OR m.pos = 'expression' THEN RETURN jsonb_build_object('ok', false, 'reason', 'word_vs_expression'); END IF;
  aa := private.d10_card_own_articles_v1(a.id);
  ma := private.d10_card_own_articles_v1(m.id);
  IF a.pos = m.pos THEN
    -- R2
    IF private.d10_identity_same_records_v2(a.id,m.id) THEN
      IF lower(btrim(a.lemma)) = ANY (private.d10_identity_forms_v2(m.id)) OR lower(btrim(m.lemma)) = ANY (private.d10_identity_forms_v2(a.id)) THEN
        RETURN jsonb_build_object('ok', true, 'rule', 'R2', 'proof', 'same_own_article', 'articles', (SELECT to_jsonb(array_agg(x ORDER BY x)) FROM unnest(aa) x WHERE x = ANY (ma)));
      END IF;
      RETURN jsonb_build_object('ok', false, 'reason', 'same_article_not_a_variant');
    END IF;
    IF private.d10_identity_has_own_record_v2(a.id) THEN RETURN jsonb_build_object('ok', false, 'reason', 'alias_has_own_article'); END IF;
    -- R3
    IF private.d10_identity_has_own_record_v2(m.id) AND lower(btrim(a.lemma)) <> lower(btrim(m.lemma))
       AND lower(btrim(a.lemma)) = ANY (private.d10_identity_forms_v2(m.id)) THEN
      IF coalesce(a.verification_evidence -> 'Ordbokene' ->> 'registered_entry',
                  a.verification_evidence -> 'Ordbokene' -> 'evidence' ->> 'registered_entry') = 'true' THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'alias_registered_in_ordbokene');
      END IF;
      RETURN jsonb_build_object('ok', true, 'rule', 'R3', 'proof', 'inflected_form_without_own_article',
        'checked', a.verification_evidence -> 'Ordbokene' IS NOT NULL);
    END IF;
    RETURN jsonb_build_object('ok', false, 'reason', 'no_rule');
  END IF;
  -- R4 (different part of speech, same lemma)
  IF lower(btrim(a.lemma)) <> lower(btrim(m.lemma)) THEN RETURN jsonb_build_object('ok', false, 'reason', 'different_lemma'); END IF;
  IF private.d10_identity_has_own_record_v2(a.id) THEN RETURN jsonb_build_object('ok', false, 'reason', 'alias_has_own_article'); END IF;
  IF NOT private.d10_identity_has_own_record_v2(m.id) THEN RETURN jsonb_build_object('ok', false, 'reason', 'main_without_own_article'); END IF;
  SELECT i.result_summary ->> 'card_action' INTO last_action FROM public.lexeme_processing_items i
  WHERE i.lexeme_id = a.id ORDER BY i.created_at DESC, i.id DESC LIMIT 1;
  IF last_action IS DISTINCT FROM 'pos_not_confirmed' THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'pos_not_marked_unconfirmed', 'last_action', last_action);
  END IF;
  RETURN jsonb_build_object('ok', true, 'rule', 'R4', 'proof', 'pos_not_confirmed_other_pos_has_own_article',
    'main_pos', m.pos, 'main_articles', to_jsonb(ma));
END $function$
