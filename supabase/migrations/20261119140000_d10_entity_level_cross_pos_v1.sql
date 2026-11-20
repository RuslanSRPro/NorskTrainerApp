-- 20261119140000_d10_entity_level_cross_pos_v1.sql
-- C-1119-08 (agreed 20.11.2026): homographs of ANOTHER part of speech. One spelling = one frequency (the corpora do
-- not know the part of speech): være (noun, rare) got F1 because its forms are the forms of the verb være, as the
-- main card was chosen per part of speech only. Now, among the main cards (per part of speech) of one spelling:
--   - the cards known to learners (Lexin learner entry, or Kelly with that part of speech) own the value; if there are
--     two or more of them (vare goods / vare last) each keeps the value and gets the adjustment 'pos_shared';
--   - if none is known to learners: one card owns it, by part of speech verb > noun > adjective > adverb > other;
--   - every other card: 'homograph_shared', level unknown (as a second homograph of the same part of speech).
-- Measurements are not touched; only the levels are recomputed (no API). Rule version zipf_v2.
BEGIN;

CREATE OR REPLACE FUNCTION private.d10_kelly_cefr_v1(p_lemma text, p_pos text)
RETURNS text LANGUAGE sql STABLE SET search_path = pg_catalog, public AS $$
  SELECT k.cefr_level FROM public.kelly_import_staging k
  WHERE lower(k.lemma) = lower(p_lemma)
    AND (CASE k.pos_raw WHEN 'v' THEN 'verb' WHEN 'n' THEN 'noun' WHEN 'adj' THEN 'adjective' WHEN 'adv' THEN 'adverb'
         WHEN 'prep' THEN 'preposition' WHEN 'pron' THEN 'pronoun' WHEN 'conj' THEN 'conjunction'
         WHEN 'det' THEN 'determiner' WHEN 'interj' THEN 'interjection' ELSE k.pos_raw END) = p_pos
  ORDER BY k.rank LIMIT 1
$$;

CREATE OR REPLACE FUNCTION private.d10_lexin_learner_v1(p_lexeme_id uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog, public AS $$
  SELECT coalesce((SELECT v.rating -> 'sources' ->> 'lexin' = 'learner_entry'
                   FROM public.verification_stars_v1 v WHERE v.entity_id = p_lexeme_id LIMIT 1), false)
$$;

-- 'owner' | 'co_owner' (two or more learner cards of other parts of speech) | 'not_owner'
CREATE OR REPLACE FUNCTION private.d10_spelling_owner_v1(p_lexeme_id uuid)
RETURNS text LANGUAGE sql STABLE SET search_path = pg_catalog, public AS $$
  WITH me AS (SELECT l.id, l.lemma FROM public.lexemes l WHERE l.id = p_lexeme_id),
  cards AS (
    SELECT l.id, l.pos,
           (private.d10_lexin_learner_v1(l.id) OR private.d10_kelly_cefr_v1(l.lemma, l.pos) IS NOT NULL) AS learner,
           CASE l.pos WHEN 'verb' THEN 1 WHEN 'noun' THEN 2 WHEN 'adjective' THEN 3 WHEN 'adverb' THEN 4 ELSE 5 END AS ord
    FROM me JOIN public.lexemes l ON lower(l.lemma) = lower(me.lemma)
    WHERE coalesce(l.is_learning_lexeme, true) AND private.d10_is_main_homograph_v1(l.id)),
  pick AS (
    SELECT c.id FROM cards c
    WHERE c.learner OR NOT EXISTS (SELECT 1 FROM cards x WHERE x.learner)
    ORDER BY c.learner DESC, c.ord, c.id)
  SELECT CASE
    WHEN NOT private.d10_is_main_homograph_v1(p_lexeme_id) THEN 'not_owner'
    WHEN (SELECT count(*) FROM cards) <= 1 THEN 'owner'
    WHEN EXISTS (SELECT 1 FROM cards WHERE learner) THEN
      CASE WHEN NOT coalesce((SELECT learner FROM cards WHERE id = p_lexeme_id), false) THEN 'not_owner'
           WHEN (SELECT count(*) FROM cards WHERE learner) > 1 THEN 'co_owner' ELSE 'owner' END
    WHEN (SELECT id FROM pick LIMIT 1) = p_lexeme_id THEN 'owner'
    ELSE 'not_owner' END
$$;
REVOKE ALL ON FUNCTION private.d10_kelly_cefr_v1(text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.d10_lexin_learner_v1(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.d10_spelling_owner_v1(uuid) FROM PUBLIC;

CREATE OR REPLACE FUNCTION private.d10_entity_level_compute_v1(p_lexeme_id uuid, p_expression_id uuid,
  p_subtitles_offset numeric DEFAULT NULL)
RETURNS text LANGUAGE plpgsql SET search_path = pg_catalog, public, private AS $$
DECLARE
  v_rule constant text := 'zipf_v2';   -- C-1119-08: homographs of another part of speech
  v_by jsonb := '{}'::jsonb;
  v_aligned numeric[] := '{}';
  v_measured integer := 0;
  v_zipf numeric; v_spread numeric; v_band_freq text; v_band text;
  v_adj jsonb := '[]'::jsonb;
  v_shared boolean := false;
  v_kelly text;
  v_manual text;
  v_lexin boolean := false;
  v_restrictive boolean := false;
  r record;
  v_lemma text; v_pos text;
  v_owner text;
BEGIN
  IF (p_lexeme_id IS NULL) = (p_expression_id IS NULL) THEN RAISE EXCEPTION 'D10_LEVEL_ONE_ENTITY'; END IF;
  FOR r IN SELECT f.source, f.method, f.raw, f.zipf FROM private.d10_entity_frequency_v1 f
           WHERE (p_lexeme_id IS NOT NULL AND f.lexeme_id = p_lexeme_id)
              OR (p_expression_id IS NOT NULL AND f.expression_id = p_expression_id) LOOP
    IF r.method <> 'not_measurable' THEN v_measured := v_measured + 1; END IF;
    IF r.zipf IS NOT NULL THEN
      v_by := v_by || jsonb_build_object(r.source, round(r.zipf, 3));
      IF r.source = 'nb_ngram_avis' THEN v_aligned := v_aligned || r.zipf;
      ELSIF r.source = 'sprakbanken_v1' THEN v_aligned := v_aligned || (r.zipf - 0.4);
      ELSIF r.source = 'opensubtitles_2018' AND p_subtitles_offset IS NOT NULL THEN
        v_aligned := v_aligned || (r.zipf + p_subtitles_offset);
      END IF;
    END IF;
  END LOOP;
  IF cardinality(v_aligned) > 0 THEN
    SELECT percentile_cont(0.5) WITHIN GROUP (ORDER BY x)::numeric, max(x) - min(x)
      INTO v_zipf, v_spread FROM unnest(v_aligned) x;
    v_band_freq := private.d10_zipf_band_v1(v_zipf);
  ELSIF v_measured > 0 THEN
    v_band_freq := 'F7';                       -- measured, found in no source above its floor
  ELSE
    v_band_freq := 'unknown';
  END IF;
  v_band := v_band_freq;

  IF p_lexeme_id IS NOT NULL THEN
    SELECT l.lemma, l.pos INTO v_lemma, v_pos FROM public.lexemes l WHERE l.id = p_lexeme_id;
    v_owner := private.d10_spelling_owner_v1(p_lexeme_id);
    IF v_owner = 'not_owner' THEN
      v_shared := true; v_band := 'unknown';
      v_adj := v_adj || jsonb_build_array('homograph_shared');
    ELSE
      v_kelly := private.d10_kelly_cefr_v1(v_lemma, v_pos);
      v_lexin := private.d10_lexin_learner_v1(p_lexeme_id);
      -- the spelling has another learner card of another part of speech (vare goods / vare last): both keep the value
      IF v_owner = 'co_owner' THEN v_adj := v_adj || jsonb_build_array('pos_shared'); END IF;
    END IF;
  ELSE
    SELECT e.lemma INTO v_lemma FROM public.expression_catalog e WHERE e.id = p_expression_id;
    v_lexin := EXISTS (SELECT 1 FROM public.entity_translations t
                       WHERE t.expression_id = p_expression_id AND lower(t.source) = 'lexin')
            OR EXISTS (SELECT 1 FROM public.verification_stars_v1 v WHERE v.entity_id = p_expression_id
                       AND coalesce(v.rating -> 'sources' ->> 'lexin', 'none') NOT IN ('none', ''));
    -- every NAOB explanation of exactly this expression carries a restrictive label
    SELECT count(*) > 0 AND bool_and(coalesce(g.context_label, '') ~*
             '(foreld|dialekt|sjeld|eldre|gammeld|fagspr|histor|nedsett|vulg|litter|poet|bibel|sjømanns|slang)')
      INTO v_restrictive
    FROM public.naob_expression_glosses g
    WHERE lower(g.expression_lemma) = lower(v_lemma) AND g.gloss_type = 'direct' AND g.stale_at IS NULL
      AND lower(g.gloss_text) !~ '^\s*se\s';
  END IF;

  IF NOT v_shared AND v_band <> 'unknown' THEN
    IF coalesce(v_lexin, false) THEN v_band := private.d10_band_shift_v1(v_band, 1); v_adj := v_adj || jsonb_build_array('lexin_up'); END IF;
    IF coalesce(v_restrictive, false) THEN v_band := private.d10_band_shift_v1(v_band, -1); v_adj := v_adj || jsonb_build_array('restrictive_down'); END IF;
  END IF;
  SELECT m.band INTO v_manual FROM private.d10_entity_level_manual_v1 m
  WHERE (p_lexeme_id IS NOT NULL AND m.lexeme_id = p_lexeme_id) OR (p_expression_id IS NOT NULL AND m.expression_id = p_expression_id);
  IF v_manual IS NOT NULL THEN v_band := v_manual; v_adj := v_adj || jsonb_build_array('manual'); END IF;

  IF p_lexeme_id IS NOT NULL THEN
    INSERT INTO private.d10_entity_level_v1 AS t (lexeme_id, zipf_by_source, zipf, sources, spread, check_needed,
      band_frequency, band, adjustments, cefr_kelly, homograph_shared, rule_version, computed_at)
    VALUES (p_lexeme_id, v_by, round(v_zipf, 3), cardinality(v_aligned), round(v_spread, 3), coalesce(v_spread > 0.8, false),
      v_band_freq, v_band, v_adj, v_kelly, v_shared, v_rule, now())
    ON CONFLICT (lexeme_id) WHERE lexeme_id IS NOT NULL DO UPDATE SET zipf_by_source = excluded.zipf_by_source,
      zipf = excluded.zipf, sources = excluded.sources, spread = excluded.spread, check_needed = excluded.check_needed,
      band_frequency = excluded.band_frequency, band = excluded.band, adjustments = excluded.adjustments,
      cefr_kelly = excluded.cefr_kelly, homograph_shared = excluded.homograph_shared, rule_version = excluded.rule_version,
      computed_at = excluded.computed_at;
  ELSE
    INSERT INTO private.d10_entity_level_v1 AS t (expression_id, zipf_by_source, zipf, sources, spread, check_needed,
      band_frequency, band, adjustments, cefr_kelly, homograph_shared, rule_version, computed_at)
    VALUES (p_expression_id, v_by, round(v_zipf, 3), cardinality(v_aligned), round(v_spread, 3), coalesce(v_spread > 0.8, false),
      v_band_freq, v_band, v_adj, NULL, false, v_rule, now())
    ON CONFLICT (expression_id) WHERE expression_id IS NOT NULL DO UPDATE SET zipf_by_source = excluded.zipf_by_source,
      zipf = excluded.zipf, sources = excluded.sources, spread = excluded.spread, check_needed = excluded.check_needed,
      band_frequency = excluded.band_frequency, band = excluded.band, adjustments = excluded.adjustments,
      rule_version = excluded.rule_version, computed_at = excluded.computed_at;
  END IF;
  RETURN v_band;
END $$;

-- recompute every stored level with the new rule (no API)
SELECT public.d10_entity_level_recompute_v1(1000000);

COMMIT;
