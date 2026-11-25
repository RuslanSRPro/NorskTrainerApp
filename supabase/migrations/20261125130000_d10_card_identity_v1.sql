-- C-1123-29 (25.11.2026, agreed): card identity - duplicates and cards whose part of speech no source confirms are
-- hidden automatically (never deleted) and restored automatically when the evidence changes. No manual review.
-- Rules (each re-checked inside the hiding function, so no caller can hide wrongly):
--   R1 expression variants: same identity without "å" / case / spaces (existing D28 rule) or the same text with the
--      parentheses removed ("i tillegg (til)" = "i tillegg til"); at least one of the two is bound to the catalog;
--      R1f the same expression with its verb in another form ("bryr seg om" = "bry seg om"), see the proof;
--   R2 spelling variants: same part of speech, the SAME own Ordbokene article (form table or binding), the lemma of
--      one is a form / alternative of the other (dryg / drøy);
--   R3 inflected form as a second card: same part of speech, the card has NO own article, its lemma is a form of a
--      card that has one, Ordbokene did not register it (bryr -> bry);
--   R4 part of speech not confirmed: the last analysis marked the card pos_not_confirmed, it has no own article, and
--      the same lemma has a card of another part of speech with its own article (best adverb -> best adjective).
-- The main card is chosen by evidence of content (catalog / own article, translations, example), then by progress
-- repetitions, then the older card. Learning progress follows the main card; if both cards have progress of the same
-- user, the row with more repetitions stays (the other is saved in the backup). Hiding = the existing D28 link
-- (reason confirmed_unit_duplicate), so every existing redirect (canonical id, write guard, history) keeps working.
-- Automatic: at the end of every job (d10_problem_cards_refresh_job_v1) the cards of the job are swept: new duplicates
-- hidden, hidden cards whose proof no longer holds restored. One-time backfill: d10_card_identity_backfill_v1(dry_run).
-- Guarded: the job-end hook is added by an exact anchor (once); re-run is safe.

-- 1. evidence helpers --------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION private.d10_card_own_articles_v1(p_id uuid)
RETURNS bigint[] LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO pg_catalog, public, private AS $f$
  SELECT coalesce(array_agg(DISTINCT a ORDER BY a), '{}'::bigint[]) FROM (
    SELECT b.article_id a FROM private.authoritative_morphology_article_bindings_v2 b
    WHERE b.lexeme_id = p_id AND b.is_active AND b.dictionary_code = 'bm'
    UNION
    SELECT d.article_id FROM public.lexeme_form_display_v2 d WHERE d.lexeme_id = p_id AND d.dictionary_code = 'bm') s
$f$;

CREATE OR REPLACE FUNCTION private.d10_card_forms_v1(p_id uuid)
RETURNS text[] LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO pg_catalog, public, private AS $f$
  SELECT coalesce(array_agg(DISTINCT lower(btrim(v))), '{}'::text[])
  FROM public.lexeme_form_display_v2 d, unnest(d.primary_values || d.alternative_values) v WHERE d.lexeme_id = p_id
$f$;

CREATE OR REPLACE FUNCTION private.d10_expression_identity_loose_v1(p_text text)
RETURNS text LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path TO pg_catalog, public AS $f$
  SELECT btrim(regexp_replace(regexp_replace(public.d10_expression_lemma_identity_v1(p_text), '[()]', '', 'g'), '\s+', ' ', 'g'))
$f$;

-- evidence of content: catalog / own article 1000, uk translation 100, en 50, Norwegian example 50
CREATE OR REPLACE FUNCTION private.d10_card_evidence_score_v1(p_id uuid)
RETURNS integer LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO pg_catalog, public, private AS $f$
  SELECT (CASE WHEN EXISTS (SELECT 1 FROM public.expression_catalog e WHERE e.lexeme_id = p_id)
                 OR cardinality(private.d10_card_own_articles_v1(p_id)) > 0 THEN 1000 ELSE 0 END)
       + (CASE WHEN EXISTS (SELECT 1 FROM public.entity_translations t WHERE t.lexeme_id = p_id AND t.language_code = 'uk'
                 AND nullif(btrim(t.translation), '') IS NOT NULL) THEN 100 ELSE 0 END)
       + (CASE WHEN EXISTS (SELECT 1 FROM public.entity_translations t WHERE t.lexeme_id = p_id AND t.language_code = 'en'
                 AND nullif(btrim(t.translation), '') IS NOT NULL) THEN 50 ELSE 0 END)
       + (CASE WHEN EXISTS (SELECT 1 FROM public.entity_examples x WHERE x.lexeme_id = p_id AND x.language_code = 'nb'
                 AND nullif(btrim(x.example_text), '') IS NOT NULL) THEN 50 ELSE 0 END)
$f$;

CREATE OR REPLACE FUNCTION private.d10_card_repetitions_v1(p_id uuid)
RETURNS integer LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO pg_catalog, public, private AS $f$
  SELECT coalesce(sum(coalesce(p.repetitions, 0)), 0)::integer FROM public.learning_progress p WHERE p.lexeme_id = p_id
$f$;

-- true = a is the better main card than b
CREATE OR REPLACE FUNCTION private.d10_card_better_main_v1(a uuid, b uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO pg_catalog, public, private AS $f$
  SELECT (private.d10_card_evidence_score_v1(a), private.d10_card_repetitions_v1(a), -extract(epoch FROM la.created_at), la.id::text)
       > (private.d10_card_evidence_score_v1(b), private.d10_card_repetitions_v1(b), -extract(epoch FROM lb.created_at), lb.id::text)
  FROM public.lexemes la, public.lexemes lb WHERE la.id = a AND lb.id = b
$f$;

-- 2. proof (no writes): which rule makes p_alias a hidden card of p_main ----------------------------------------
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

-- 3. hide (the D28 link) -------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.d10_hide_identity_card_v1(p_alias uuid, p_main uuid, p_job_id uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog, public, private AS $f$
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
END $f$;

-- 4. restore: a hidden card of this mechanism whose proof no longer holds comes back (progress stays on the main) --
CREATE OR REPLACE FUNCTION public.d10_restore_identity_card_v1(p_alias uuid, p_job_id uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog, public, private AS $f$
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
END $f$;

-- 5. candidates of a set of cards (both directions), set-based: articles / forms / identities read once ---------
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
  pairs AS (
    -- R1
    SELECT x.id a, y.id b FROM me m JOIN ex x ON x.id = m.id JOIN ex y ON y.k = x.k AND y.id <> x.id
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

-- 6. sweep: hide proven pairs, restore hidden cards whose proof broke ---------------------------------------------
CREATE OR REPLACE FUNCTION public.d10_card_identity_sweep_v1(p_ids uuid[], p_job_id uuid DEFAULT NULL, p_dry_run boolean DEFAULT true)
RETURNS TABLE(action text, rule text, hidden_lemma text, hidden_pos text, hidden_id uuid, main_lemma text, main_pos text,
  main_id uuid, detail text) LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog, public, private AS $f$
DECLARE c record; proof jsonb; res jsonb; k record;
BEGIN
  IF p_ids IS NULL OR cardinality(p_ids) = 0 THEN RETURN; END IF;
  FOR c IN SELECT * FROM private.d10_card_identity_candidates_v1(p_ids) LOOP
    proof := private.d10_card_identity_proof_v1(c.alias_id, c.main_id);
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
END $f$;

-- 7. job sweep (called at the end of every job) and one-time backfill ---------------------------------------------
CREATE OR REPLACE FUNCTION public.d10_card_identity_job_sweep_v1(p_job_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog, public, private SET statement_timeout TO '15s' AS $f$
DECLARE v_ids uuid[]; v_out jsonb;
BEGIN
  SELECT coalesce(array_agg(DISTINCT q.c), '{}') INTO v_ids FROM (
    SELECT coalesce(i.lexeme_id, e.lexeme_id) c FROM public.lexeme_processing_items i
    LEFT JOIN public.expression_catalog e ON e.id = i.expression_id
    WHERE i.job_id = p_job_id AND coalesce(i.lexeme_id, e.lexeme_id) IS NOT NULL LIMIT 1000) q;
  SELECT coalesce(jsonb_agg(to_jsonb(s)), '[]'::jsonb) INTO v_out FROM public.d10_card_identity_sweep_v1(v_ids, p_job_id, false) s;
  RETURN jsonb_build_object('ok', true, 'cards', cardinality(v_ids), 'actions', v_out);
END $f$;

CREATE OR REPLACE FUNCTION public.d10_card_identity_backfill_v1(p_dry_run boolean DEFAULT true)
RETURNS TABLE(action text, rule text, hidden_lemma text, hidden_pos text, hidden_id uuid, main_lemma text, main_pos text,
  main_id uuid, detail text) LANGUAGE sql SECURITY DEFINER SET search_path TO pg_catalog, public, private AS $f$
  SELECT * FROM public.d10_card_identity_sweep_v1(
    (SELECT coalesce(array_agg(l.id), '{}') FROM public.lexemes l
     WHERE coalesce(l.dictionary_status, 'active') <> 'excluded' AND coalesce(l.homograph_key, '') = ''),
    NULL, p_dry_run)
$f$;

REVOKE ALL ON FUNCTION private.d10_card_own_articles_v1(uuid), private.d10_card_forms_v1(uuid),
  private.d10_card_evidence_score_v1(uuid), private.d10_card_repetitions_v1(uuid), private.d10_card_better_main_v1(uuid, uuid),
  private.d10_card_identity_proof_v1(uuid, uuid), private.d10_card_identity_candidates_v1(uuid[]),
  public.d10_hide_identity_card_v1(uuid, uuid, uuid), public.d10_restore_identity_card_v1(uuid, uuid),
  public.d10_card_identity_sweep_v1(uuid[], uuid, boolean), public.d10_card_identity_job_sweep_v1(uuid),
  public.d10_card_identity_backfill_v1(boolean) FROM PUBLIC, anon, authenticated;

-- 8. job-end hook: the sweep runs first in d10_problem_cards_refresh_job_v1 (so the problem list sees the result);
--    a failing sweep never breaks the refresh. Exact anchor, once; patched by the live text (Q4).
DO $patch$
DECLARE old_def text; needle text := '  IF p_job_id IS NULL THEN RAISE EXCEPTION ''INVALID_JOB_ID''; END IF;'; addition text;
BEGIN
  SELECT replace(pg_get_functiondef('public.d10_problem_cards_refresh_job_v1(uuid)'::regprocedure), chr(13), '') INTO old_def;
  IF position('C-1123-29 card identity' IN old_def) > 0 THEN RAISE NOTICE 'C-1123-29: hook already present'; RETURN; END IF;
  IF (length(old_def) - length(replace(old_def, needle, ''))) / length(needle) <> 1 THEN
    RAISE EXCEPTION 'C-1123-29: refresh_job anchor must match exactly once - nothing changed';
  END IF;
  addition := needle || E'\n  -- C-1123-29 card identity: hide proven duplicates / unconfirmed POS cards of this job, restore broken ones\n'
    || E'  BEGIN\n    PERFORM public.d10_card_identity_job_sweep_v1(p_job_id);\n'
    || E'  EXCEPTION WHEN OTHERS THEN\n    RAISE WARNING ''C-1123-29 card identity sweep failed for job %: %'', p_job_id, SQLERRM;\n  END;';
  EXECUTE replace(old_def, needle, addition);
END $patch$;
