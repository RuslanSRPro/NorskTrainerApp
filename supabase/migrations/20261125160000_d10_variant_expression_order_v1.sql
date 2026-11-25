-- 20261125160000_d10_variant_expression_order_v1.sql (C-1123-32)
-- Found by 720 (25.11): "[rank|rett] som et lys" and "[rett|rank] som et lys" are two cards of one dictionary
-- entry - the same alternatives in another order. The loose identity (C-1123-31) keeps the order, R1v only knows
-- a spelling card without brackets. New proof R1o: both lemmas have alternatives and give exactly the same set of
-- spellings -> the same entry; the card with less evidence is hidden (D28 link, reversible, nothing deleted).
-- Replaces private.d10_card_identity_proof_v1 and private.d10_card_identity_candidates_v1 (copied from
-- 20261125150000 with the R1o lines added). Nothing else changes.

CREATE OR REPLACE FUNCTION private.d10_card_identity_proof_v1(p_alias uuid, p_main uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO pg_catalog, public, private AS $f$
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
                       AND cardinality(private.d10_card_own_articles_v1(v.id)) > 0
                       AND fa = ANY (private.d10_card_forms_v1(v.id)))
         AND NOT EXISTS (SELECT 1 FROM public.lexemes w WHERE lower(btrim(w.lemma)) = fa AND w.pos = 'verb'
                       AND coalesce(w.dictionary_status, 'active') <> 'excluded'
                       AND cardinality(private.d10_card_own_articles_v1(w.id)) > 0)
         AND NOT EXISTS (SELECT 1 FROM public.expression_catalog e WHERE e.lexeme_id = a.id)
         AND EXISTS (SELECT 1 FROM public.expression_catalog e WHERE e.lexeme_id = m.id) THEN
        RETURN jsonb_build_object('ok', true, 'rule', 'R1', 'proof', 'verb_form_in_expression', 'form', fa, 'lemma', fm);
      END IF;
      -- R1o (C-1123-32): the same entry with its alternatives in another order ("[rett|rank] som et lys" =
      -- "[rank|rett] som et lys"): exactly the same set of spellings. Both may have a catalog entry (the same entry
      -- written twice); the better card by evidence stays (orientation of the candidates).
      IF a.lemma LIKE '%[%' AND m.lemma LIKE '%[%'
         AND (SELECT array_agg(x ORDER BY x) FROM unnest(private.d10_expression_spellings_loose_v1(a.lemma)) x)
           = (SELECT array_agg(x ORDER BY x) FROM unnest(private.d10_expression_spellings_loose_v1(m.lemma)) x) THEN
        RETURN jsonb_build_object('ok', true, 'rule', 'R1', 'proof', 'same_spellings_other_order');
      END IF;
      -- R1v (C-1123-31): the hidden one is one spelling of the main one's dictionary entry with alternatives
      -- ("bli skilt" of "[være|bli] skilt"); never when the hidden one has its own catalog entry (then it is an
      -- entry of its own in the dictionary and stays)
      IF m.lemma LIKE '%[%' AND ka = ANY (private.d10_expression_spellings_loose_v1(m.lemma))
         AND NOT EXISTS (SELECT 1 FROM public.expression_catalog e WHERE e.lexeme_id = a.id)
         AND EXISTS (SELECT 1 FROM public.expression_catalog e WHERE e.lexeme_id = m.id) THEN
        RETURN jsonb_build_object('ok', true, 'rule', 'R1', 'proof', 'spelling_of_entry_with_alternatives');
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
    IF aa && ma THEN
      IF lower(btrim(a.lemma)) = ANY (private.d10_card_forms_v1(m.id)) OR lower(btrim(m.lemma)) = ANY (private.d10_card_forms_v1(a.id)) THEN
        RETURN jsonb_build_object('ok', true, 'rule', 'R2', 'proof', 'same_own_article', 'articles', (SELECT to_jsonb(array_agg(x ORDER BY x)) FROM unnest(aa) x WHERE x = ANY (ma)));
      END IF;
      RETURN jsonb_build_object('ok', false, 'reason', 'same_article_not_a_variant');
    END IF;
    IF cardinality(aa) > 0 THEN RETURN jsonb_build_object('ok', false, 'reason', 'alias_has_own_article'); END IF;
    -- R3
    IF cardinality(ma) > 0 AND lower(btrim(a.lemma)) <> lower(btrim(m.lemma))
       AND lower(btrim(a.lemma)) = ANY (private.d10_card_forms_v1(m.id)) THEN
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
  IF cardinality(aa) > 0 THEN RETURN jsonb_build_object('ok', false, 'reason', 'alias_has_own_article'); END IF;
  IF cardinality(ma) = 0 THEN RETURN jsonb_build_object('ok', false, 'reason', 'main_without_own_article'); END IF;
  SELECT i.result_summary ->> 'card_action' INTO last_action FROM public.lexeme_processing_items i
  WHERE i.lexeme_id = a.id ORDER BY i.created_at DESC, i.id DESC LIMIT 1;
  IF last_action IS DISTINCT FROM 'pos_not_confirmed' THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'pos_not_marked_unconfirmed', 'last_action', last_action);
  END IF;
  RETURN jsonb_build_object('ok', true, 'rule', 'R4', 'proof', 'pos_not_confirmed_other_pos_has_own_article',
    'main_pos', m.pos, 'main_articles', to_jsonb(ma));
END $f$;

CREATE OR REPLACE FUNCTION private.d10_card_identity_candidates_v1(p_ids uuid[])
RETURNS TABLE(alias_id uuid, main_id uuid) LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO pg_catalog, public, private AS $f$
  WITH act AS MATERIALIZED (
    SELECT l.id, l.lemma, l.pos, lower(btrim(l.lemma)) lname FROM public.lexemes l
    WHERE coalesce(l.dictionary_status, 'active') <> 'excluded' AND coalesce(l.homograph_key, '') = ''),
  me AS MATERIALIZED (SELECT a.* FROM act a WHERE a.id = ANY (p_ids)),
  arts AS MATERIALIZED (
    SELECT b.lexeme_id, b.article_id FROM private.authoritative_morphology_article_bindings_v2 b
    WHERE b.is_active AND b.dictionary_code = 'bm'
    UNION SELECT d.lexeme_id, d.article_id FROM public.lexeme_form_display_v2 d WHERE d.dictionary_code = 'bm'),
  forms AS MATERIALIZED (
    SELECT DISTINCT d.lexeme_id, lower(btrim(v)) form FROM public.lexeme_form_display_v2 d,
      unnest(d.primary_values || d.alternative_values) v),
  ex AS MATERIALIZED (
    SELECT a.id, private.d10_expression_identity_loose_v1(a.lemma) k FROM act a WHERE a.pos = 'expression'),
  -- C-1123-31: every spelling of an entry with alternatives ("[være|bli] skilt" -> "være skilt", "bli skilt")
  exs AS MATERIALIZED (
    SELECT a.id, unnest(private.d10_expression_spellings_loose_v1(a.lemma)) k FROM act a
    WHERE a.pos = 'expression' AND a.lemma LIKE '%[%'),
  pairs AS (
    -- R1v: one expression is a spelling of the other's entry with alternatives
    SELECT x.id a, y.id b FROM me m JOIN ex x ON x.id = m.id JOIN exs y ON y.k = x.k AND y.id <> x.id
    UNION
    SELECT x.id, y.id FROM me m JOIN exs x ON x.id = m.id JOIN ex y ON y.k = x.k AND y.id <> x.id
    UNION
    -- R1o: two entries with alternatives sharing a spelling (the proof requires the same set)
    SELECT x.id, y.id FROM me m JOIN exs x ON x.id = m.id JOIN exs y ON y.k = x.k AND y.id <> x.id
    UNION
    -- R1
    SELECT x.id, y.id FROM me m JOIN ex x ON x.id = m.id JOIN ex y ON y.k = x.k AND y.id <> x.id
    UNION
    -- R1f: the first word of one expression is a form of the verb that starts the other, the rest is identical
    SELECT x.id, y.id FROM me m JOIN ex x ON x.id = m.id AND x.k LIKE '% %'
      JOIN ex y ON y.id <> x.id AND y.k LIKE '% %'
       AND substr(y.k, length(split_part(y.k, ' ', 1)) + 1) = substr(x.k, length(split_part(x.k, ' ', 1)) + 1)
       AND split_part(y.k, ' ', 1) <> split_part(x.k, ' ', 1)
      JOIN act v ON v.pos = 'verb' AND (v.lname = split_part(y.k, ' ', 1) OR v.lname = split_part(x.k, ' ', 1))
      JOIN forms fv ON fv.lexeme_id = v.id
       AND fv.form IN (split_part(x.k, ' ', 1), split_part(y.k, ' ', 1)) AND fv.form <> v.lname
    UNION
    -- R2: same article
    SELECT x.id, y.id FROM me x JOIN arts ax ON ax.lexeme_id = x.id JOIN arts ay ON ay.article_id = ax.article_id
      AND ay.lexeme_id <> x.id JOIN act y ON y.id = ay.lexeme_id AND y.pos = x.pos
    WHERE x.pos <> 'expression'
    UNION
    -- R3: x is a form of y
    SELECT x.id, y.id FROM me x JOIN forms fy ON fy.form = x.lname JOIN act y ON y.id = fy.lexeme_id
      AND y.pos = x.pos AND y.id <> x.id WHERE x.pos <> 'expression'
    UNION
    -- R3: y is a form of x
    SELECT x.id, y.id FROM me x JOIN forms fx ON fx.lexeme_id = x.id JOIN act y ON y.lname = fx.form
      AND y.pos = x.pos AND y.id <> x.id WHERE x.pos <> 'expression'
    UNION
    -- R4: same lemma, another part of speech
    SELECT x.id, y.id FROM me x JOIN act y ON y.lname = x.lname AND y.pos <> x.pos AND y.id <> x.id
    WHERE x.pos <> 'expression' AND y.pos <> 'expression'),
  uniq AS (SELECT DISTINCT least(a::text, b::text)::uuid a, greatest(a::text, b::text)::uuid b FROM pairs)
  -- orient each pair: the better main card stays
  SELECT CASE WHEN private.d10_card_better_main_v1(u.a, u.b) THEN u.b ELSE u.a END,
         CASE WHEN private.d10_card_better_main_v1(u.a, u.b) THEN u.a ELSE u.b END
  FROM uniq u
$f$;
