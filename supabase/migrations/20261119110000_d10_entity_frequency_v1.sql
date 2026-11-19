-- 20261119110000_d10_entity_frequency_v1.sql
-- C-1119-05 (agreed 19.11.2026, CHANGELOG 19.11 "levels and frequency"): the frequency of words and expressions
-- from several corpora and the display level made from it.
--   * frequency (private.d10_entity_frequency_v1): one row per card / expression and source; the worker
--     frequency-level-worker measures each entity once, after the analysis that brought it (no sweep of the base):
--       nb_ngram_avis      NB N-gram API, newspapers 1990-2021, 1-3 words (relative frequency per year, mean)
--       sprakbanken_v1     Spraakbanken n-grams bokmaal 1-6 words, 1175 million words (Storage freq-sources/
--                          sprakbanken/v1, frequency >= 20; a noe/noen slot inside an expression is a pattern)
--       opensubtitles_2018 public.word_frequency_reference (words only; the list is cut at 55 000 words, so its
--                          scale is aligned against the API by the median difference, see below)
--     ipm = occurrences per million words, zipf = log10(ipm) + 3; raw 0 = measured and not found (frequency below
--     the source's floor), method 'not_measurable' = the source cannot measure this entity.
--   * level (private.d10_entity_level_v1), computed only from the stored frequencies (rules change -> recompute,
--     no API): each source aligned to the API scale (Spraakbanken -0.4, measured on 142 expressions of hånd / gå;
--     subtitles by the median difference to the API over the words measured by both, once there are >= 30), the
--     median of the aligned values, spread > 0.8 -> check_needed (homograph / form clash, e.g. «i hende»);
--     band F1 >= 4.4, F2 >= 4.15, F3 >= 3.95, F4 >= 3.5, F5 >= 3.0, F6 >= 2.0, F7 below (also: measured, found
--     nowhere), unknown (nothing measurable); then: in Lexin -> one band up; an expression whose NAOB explanations all
--     carry a restrictive label -> one band down; a teacher's band (private.d10_entity_level_manual_v1) wins.
--     A homograph card that is not the main one (homograph_key II, III, IV ...; the main card has no key) -> the
--     written form's frequency is shared -> band unknown, homograph_shared; Kelly CEFR only for a main card whose
--     part of speech matches the Kelly entry.
--   * the old fields (lexemes.cefr*, frequency_*, expression_catalog.cefr / frequency_*) are not touched.
BEGIN;

CREATE TABLE IF NOT EXISTS private.d10_entity_frequency_v1 (
  id bigserial PRIMARY KEY,
  lexeme_id uuid REFERENCES public.lexemes(id) ON DELETE CASCADE,
  expression_id uuid REFERENCES public.expression_catalog(id) ON DELETE CASCADE,
  source text NOT NULL CHECK (source IN ('nb_ngram_avis', 'sprakbanken_v1', 'opensubtitles_2018')),
  method text NOT NULL CHECK (method IN ('forms', 'pattern', 'lemma_only', 'not_measurable')),
  raw numeric,
  ipm numeric,
  zipf numeric,
  terms jsonb NOT NULL DEFAULT '[]'::jsonb,
  measured_at timestamptz NOT NULL DEFAULT now(),
  CHECK ((lexeme_id IS NULL) <> (expression_id IS NULL))
);
CREATE UNIQUE INDEX IF NOT EXISTS d10_entity_frequency_v1_lexeme_idx
  ON private.d10_entity_frequency_v1 (lexeme_id, source) WHERE lexeme_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS d10_entity_frequency_v1_expression_idx
  ON private.d10_entity_frequency_v1 (expression_id, source) WHERE expression_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS private.d10_entity_level_v1 (
  id bigserial PRIMARY KEY,
  lexeme_id uuid REFERENCES public.lexemes(id) ON DELETE CASCADE,
  expression_id uuid REFERENCES public.expression_catalog(id) ON DELETE CASCADE,
  zipf_by_source jsonb NOT NULL DEFAULT '{}'::jsonb,
  zipf numeric,
  sources integer NOT NULL DEFAULT 0,
  spread numeric,
  check_needed boolean NOT NULL DEFAULT false,
  band_frequency text,
  band text NOT NULL CHECK (band IN ('F1', 'F2', 'F3', 'F4', 'F5', 'F6', 'F7', 'unknown')),
  adjustments jsonb NOT NULL DEFAULT '[]'::jsonb,
  cefr_kelly text,
  homograph_shared boolean NOT NULL DEFAULT false,
  rule_version text NOT NULL,
  computed_at timestamptz NOT NULL DEFAULT now(),
  CHECK ((lexeme_id IS NULL) <> (expression_id IS NULL))
);
CREATE UNIQUE INDEX IF NOT EXISTS d10_entity_level_v1_lexeme_idx
  ON private.d10_entity_level_v1 (lexeme_id) WHERE lexeme_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS d10_entity_level_v1_expression_idx
  ON private.d10_entity_level_v1 (expression_id) WHERE expression_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS private.d10_entity_level_manual_v1 (
  id bigserial PRIMARY KEY,
  lexeme_id uuid REFERENCES public.lexemes(id) ON DELETE CASCADE,
  expression_id uuid REFERENCES public.expression_catalog(id) ON DELETE CASCADE,
  band text NOT NULL CHECK (band IN ('F1', 'F2', 'F3', 'F4', 'F5', 'F6', 'F7')),
  note text,
  set_at timestamptz NOT NULL DEFAULT now(),
  CHECK ((lexeme_id IS NULL) <> (expression_id IS NULL))
);
CREATE UNIQUE INDEX IF NOT EXISTS d10_entity_level_manual_v1_lexeme_idx
  ON private.d10_entity_level_manual_v1 (lexeme_id) WHERE lexeme_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS d10_entity_level_manual_v1_expression_idx
  ON private.d10_entity_level_manual_v1 (expression_id) WHERE expression_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS private.d10_frequency_queue_v1 (
  id bigserial PRIMARY KEY,
  lexeme_id uuid REFERENCES public.lexemes(id) ON DELETE CASCADE,
  expression_id uuid REFERENCES public.expression_catalog(id) ON DELETE CASCADE,
  job_id uuid,
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'leased', 'done', 'failed')),
  attempts integer NOT NULL DEFAULT 0,
  lease_until timestamptz,
  last_error text,
  enqueued_at timestamptz NOT NULL DEFAULT now(),
  done_at timestamptz,
  CHECK ((lexeme_id IS NULL) <> (expression_id IS NULL))
);
CREATE UNIQUE INDEX IF NOT EXISTS d10_frequency_queue_v1_lexeme_idx
  ON private.d10_frequency_queue_v1 (lexeme_id) WHERE lexeme_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS d10_frequency_queue_v1_expression_idx
  ON private.d10_frequency_queue_v1 (expression_id) WHERE expression_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS d10_frequency_queue_v1_status_idx ON private.d10_frequency_queue_v1 (status, job_id);

ALTER TABLE private.d10_entity_frequency_v1 ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.d10_entity_level_v1 ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.d10_entity_level_manual_v1 ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.d10_frequency_queue_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.d10_entity_frequency_v1, private.d10_entity_level_v1, private.d10_entity_level_manual_v1,
  private.d10_frequency_queue_v1 FROM PUBLIC;

-- the main card of a written form + part of speech: the one without homograph_key (else the smallest key)
CREATE OR REPLACE FUNCTION private.d10_is_main_homograph_v1(p_lexeme_id uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog, public AS $$
  SELECT NOT EXISTS (
    SELECT 1 FROM public.lexemes o, public.lexemes l
    WHERE l.id = p_lexeme_id AND o.id <> l.id AND o.lemma = l.lemma AND coalesce(o.pos, '') = coalesce(l.pos, '')
      AND coalesce(o.homograph_key, '') < coalesce(l.homograph_key, ''))
$$;

CREATE OR REPLACE FUNCTION private.d10_zipf_band_v1(p_zipf numeric)
RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE WHEN p_zipf IS NULL THEN NULL
    WHEN p_zipf >= 4.4 THEN 'F1' WHEN p_zipf >= 4.15 THEN 'F2' WHEN p_zipf >= 3.95 THEN 'F3'
    WHEN p_zipf >= 3.5 THEN 'F4' WHEN p_zipf >= 3.0 THEN 'F5' WHEN p_zipf >= 2.0 THEN 'F6' ELSE 'F7' END
$$;

CREATE OR REPLACE FUNCTION private.d10_band_shift_v1(p_band text, p_steps integer)
RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE WHEN p_band IS NULL OR p_band = 'unknown' THEN p_band
    ELSE 'F' || greatest(1, least(7, substr(p_band, 2)::integer - p_steps))::text END
$$;

-- the offset that brings the subtitle scale to the API scale (median of api - subtitles over the words measured by
-- both); null until 30 such words exist (then subtitles are kept per source but not used in the median)
CREATE OR REPLACE FUNCTION private.d10_subtitles_offset_v1()
RETURNS numeric LANGUAGE sql STABLE SET search_path = pg_catalog, private AS $$
  SELECT CASE WHEN count(*) >= 30 THEN percentile_cont(0.5) WITHIN GROUP (ORDER BY a.zipf - s.zipf)::numeric END
  FROM private.d10_entity_frequency_v1 a
  JOIN private.d10_entity_frequency_v1 s ON s.lexeme_id = a.lexeme_id AND s.source = 'opensubtitles_2018'
  WHERE a.source = 'nb_ngram_avis' AND a.lexeme_id IS NOT NULL AND a.zipf IS NOT NULL AND s.zipf IS NOT NULL
$$;

CREATE OR REPLACE FUNCTION private.d10_entity_level_compute_v1(p_lexeme_id uuid, p_expression_id uuid,
  p_subtitles_offset numeric DEFAULT NULL)
RETURNS text LANGUAGE plpgsql SET search_path = pg_catalog, public, private AS $$
DECLARE
  v_rule constant text := 'zipf_v1';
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
    IF NOT private.d10_is_main_homograph_v1(p_lexeme_id) THEN
      v_shared := true; v_band := 'unknown';
      v_adj := v_adj || jsonb_build_array('homograph_shared');
    ELSE
      SELECT k.cefr_level INTO v_kelly FROM public.kelly_import_staging k
      WHERE lower(k.lemma) = lower(v_lemma)
        AND (CASE k.pos_raw WHEN 'v' THEN 'verb' WHEN 'n' THEN 'noun' WHEN 'adj' THEN 'adjective' WHEN 'adv' THEN 'adverb'
             WHEN 'prep' THEN 'preposition' WHEN 'pron' THEN 'pronoun' WHEN 'conj' THEN 'conjunction'
             WHEN 'det' THEN 'determiner' WHEN 'interj' THEN 'interjection' ELSE k.pos_raw END) = v_pos
      ORDER BY k.rank LIMIT 1;
      SELECT coalesce(v.rating -> 'sources' ->> 'lexin', '') = 'learner_entry' INTO v_lexin
      FROM public.verification_stars_v1 v WHERE v.entity_id = p_lexeme_id;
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

-- the job's words (learning cards) and expressions (items + family injections) that have no frequency yet
CREATE OR REPLACE FUNCTION public.d10_frequency_enqueue_job_v1(p_job_id uuid)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, private AS $$
DECLARE v_n integer := 0; v_m integer := 0;
BEGIN
  IF p_job_id IS NULL THEN RETURN 0; END IF;
  INSERT INTO private.d10_frequency_queue_v1 (lexeme_id, job_id)
  SELECT DISTINCT i.lexeme_id, p_job_id FROM public.lexeme_processing_items i
  JOIN public.lexemes l ON l.id = i.lexeme_id AND coalesce(l.is_learning_lexeme, true)
  WHERE i.job_id = p_job_id AND i.lexeme_id IS NOT NULL
    AND NOT EXISTS (SELECT 1 FROM private.d10_entity_frequency_v1 f WHERE f.lexeme_id = i.lexeme_id)
  ON CONFLICT (lexeme_id) WHERE lexeme_id IS NOT NULL DO UPDATE SET job_id = excluded.job_id,
    status = CASE WHEN private.d10_frequency_queue_v1.status = 'failed' THEN 'pending' ELSE private.d10_frequency_queue_v1.status END,
    attempts = CASE WHEN private.d10_frequency_queue_v1.status = 'failed' THEN 0 ELSE private.d10_frequency_queue_v1.attempts END;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  INSERT INTO private.d10_frequency_queue_v1 (expression_id, job_id)
  SELECT DISTINCT x.expression_id, p_job_id FROM (
    SELECT i.expression_id FROM public.lexeme_processing_items i WHERE i.job_id = p_job_id AND i.expression_id IS NOT NULL
    UNION SELECT fi.expression_id FROM private.d10_job_family_injections_v1 fi WHERE fi.job_id = p_job_id) x
  WHERE NOT EXISTS (SELECT 1 FROM private.d10_entity_frequency_v1 f WHERE f.expression_id = x.expression_id)
  ON CONFLICT (expression_id) WHERE expression_id IS NOT NULL DO UPDATE SET job_id = excluded.job_id,
    status = CASE WHEN private.d10_frequency_queue_v1.status = 'failed' THEN 'pending' ELSE private.d10_frequency_queue_v1.status END,
    attempts = CASE WHEN private.d10_frequency_queue_v1.status = 'failed' THEN 0 ELSE private.d10_frequency_queue_v1.attempts END;
  GET DIAGNOSTICS v_m = ROW_COUNT;
  RETURN v_n + v_m;
END $$;

CREATE OR REPLACE FUNCTION public.d10_frequency_pending_v1()
RETURNS integer LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, private AS $$
  SELECT count(*)::integer FROM private.d10_frequency_queue_v1
  WHERE status = 'pending' OR (status = 'leased' AND lease_until < now())
$$;

-- a page of entities with what the worker needs to build its search strings
CREATE OR REPLACE FUNCTION public.d10_frequency_lease_v1(p_limit integer DEFAULT 15, p_job_id uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, private AS $$
DECLARE v_items jsonb;
BEGIN
  IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 50 THEN RAISE EXCEPTION 'D10_FREQUENCY_LEASE_LIMIT'; END IF;
  WITH picked AS (
    SELECT q.id FROM private.d10_frequency_queue_v1 q
    WHERE q.status = 'pending' OR (q.status = 'leased' AND q.lease_until < now())
    ORDER BY (q.job_id IS NOT DISTINCT FROM p_job_id) DESC, q.enqueued_at
    LIMIT p_limit FOR UPDATE SKIP LOCKED
  ), upd AS (
    UPDATE private.d10_frequency_queue_v1 q SET status = 'leased', lease_until = now() + interval '5 minutes',
      attempts = q.attempts + 1
    FROM picked WHERE q.id = picked.id
    RETURNING q.id, q.lexeme_id, q.expression_id
  )
  SELECT coalesce(jsonb_agg(item), '[]'::jsonb) INTO v_items FROM (
    SELECT jsonb_build_object(
      'queue_id', u.id,
      'kind', CASE WHEN u.lexeme_id IS NOT NULL THEN 'word' ELSE 'expression' END,
      'id', coalesce(u.lexeme_id, u.expression_id),
      'lemma', coalesce(l.lemma, e.lemma),
      'pos', l.pos,
      'main_homograph', CASE WHEN u.lexeme_id IS NOT NULL THEN private.d10_is_main_homograph_v1(u.lexeme_id) END,
      -- the word's forms (infinitive, present, preterite, past participle / noun forms / adjective forms)
      'forms', CASE WHEN u.lexeme_id IS NOT NULL THEN (
        SELECT coalesce(jsonb_agg(DISTINCT lower(v)), '[]'::jsonb)
        FROM public.lexeme_form_display_v2 d CROSS JOIN LATERAL unnest(d.primary_values || d.alternative_values) v
        WHERE d.lexeme_id = u.lexeme_id AND btrim(v) <> '' AND v !~ '\s'
          AND d.form_key IN ('infinitive', 'present', 'preterite', 'past_participle',
            'noun_singular_indefinite', 'noun_singular_definite', 'noun_plural_indefinite', 'noun_plural_definite',
            'positive_singular_indefinite_common', 'positive_singular_indefinite_neuter', 'positive_plural',
            'positive_singular_definite', 'comparative', 'superlative', 'superlative_definite')) END,
      -- an expression: {verb: [forms]} for its first word (each alternative of "[ha|få] ...") that is a verb card
      'first_verb_forms', CASE WHEN u.expression_id IS NOT NULL THEN (
        SELECT coalesce(jsonb_object_agg(x.lemma, x.forms), '{}'::jsonb) FROM (
          SELECT vl.lemma, jsonb_agg(DISTINCT lower(v)) AS forms
          FROM public.lexemes vl
          JOIN public.lexeme_form_display_v2 d ON d.lexeme_id = vl.id
          CROSS JOIN LATERAL unnest(d.primary_values || d.alternative_values) v
          WHERE vl.pos = 'verb' AND vl.homograph_key IS NULL
            AND vl.lemma IN (SELECT regexp_split_to_table(regexp_replace(
                  split_part(regexp_replace(lower(e.lemma), '^å\s+', ''), ' ', 1), '[\[\]()]', '', 'g'), '\|'))
            AND d.form_key IN ('infinitive', 'present', 'preterite', 'past_participle')
            AND btrim(v) <> '' AND v !~ '\s'
          GROUP BY vl.lemma) x) END
    ) AS item
    FROM upd u
    LEFT JOIN public.lexemes l ON l.id = u.lexeme_id
    LEFT JOIN public.expression_catalog e ON e.id = u.expression_id
  ) s;
  RETURN jsonb_build_object('ok', true, 'items', v_items);
END $$;

-- results: [{queue_id, kind, id, error?, sources: [{source, method, raw, ipm, zipf, terms}]}]
CREATE OR REPLACE FUNCTION public.d10_frequency_record_v1(p_results jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, private AS $$
DECLARE
  r jsonb; s jsonb; v_lex uuid; v_exp uuid; v_done integer := 0; v_failed integer := 0;
  v_offset numeric := private.d10_subtitles_offset_v1();
BEGIN
  IF jsonb_typeof(p_results) <> 'array' THEN RAISE EXCEPTION 'D10_FREQUENCY_RESULTS'; END IF;
  FOR r IN SELECT * FROM jsonb_array_elements(p_results) LOOP
    v_lex := CASE WHEN r ->> 'kind' = 'word' THEN (r ->> 'id')::uuid END;
    v_exp := CASE WHEN r ->> 'kind' = 'expression' THEN (r ->> 'id')::uuid END;
    IF nullif(r ->> 'error', '') IS NOT NULL OR jsonb_typeof(r -> 'sources') <> 'array' THEN
      UPDATE private.d10_frequency_queue_v1 SET status = CASE WHEN attempts >= 3 THEN 'failed' ELSE 'pending' END,
        lease_until = NULL, last_error = left(coalesce(r ->> 'error', 'no sources'), 500)
      WHERE id = (r ->> 'queue_id')::bigint;
      v_failed := v_failed + 1;
      CONTINUE;
    END IF;
    FOR s IN SELECT * FROM jsonb_array_elements(r -> 'sources') LOOP
      IF v_lex IS NOT NULL THEN
        INSERT INTO private.d10_entity_frequency_v1 (lexeme_id, source, method, raw, ipm, zipf, terms, measured_at)
        VALUES (v_lex, s ->> 'source', s ->> 'method', (s ->> 'raw')::numeric, (s ->> 'ipm')::numeric,
          (s ->> 'zipf')::numeric, coalesce(s -> 'terms', '[]'::jsonb), now())
        ON CONFLICT (lexeme_id, source) WHERE lexeme_id IS NOT NULL DO UPDATE SET method = excluded.method,
          raw = excluded.raw, ipm = excluded.ipm, zipf = excluded.zipf, terms = excluded.terms, measured_at = now();
      ELSE
        INSERT INTO private.d10_entity_frequency_v1 (expression_id, source, method, raw, ipm, zipf, terms, measured_at)
        VALUES (v_exp, s ->> 'source', s ->> 'method', (s ->> 'raw')::numeric, (s ->> 'ipm')::numeric,
          (s ->> 'zipf')::numeric, coalesce(s -> 'terms', '[]'::jsonb), now())
        ON CONFLICT (expression_id, source) WHERE expression_id IS NOT NULL DO UPDATE SET method = excluded.method,
          raw = excluded.raw, ipm = excluded.ipm, zipf = excluded.zipf, terms = excluded.terms, measured_at = now();
      END IF;
    END LOOP;
    PERFORM private.d10_entity_level_compute_v1(v_lex, v_exp, v_offset);
    UPDATE private.d10_frequency_queue_v1 SET status = 'done', done_at = now(), lease_until = NULL, last_error = NULL
    WHERE id = (r ->> 'queue_id')::bigint;
    v_done := v_done + 1;
  END LOOP;
  RETURN jsonb_build_object('ok', true, 'done', v_done, 'failed', v_failed);
END $$;

-- all levels again from the stored frequencies (after a rule change; no API)
CREATE OR REPLACE FUNCTION public.d10_entity_level_recompute_v1(p_limit integer DEFAULT 5000)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, private AS $$
DECLARE r record; v_n integer := 0; v_offset numeric := private.d10_subtitles_offset_v1();
BEGIN
  FOR r IN SELECT DISTINCT lexeme_id, expression_id FROM private.d10_entity_frequency_v1 LIMIT p_limit LOOP
    PERFORM private.d10_entity_level_compute_v1(r.lexeme_id, r.expression_id, v_offset);
    v_n := v_n + 1;
  END LOOP;
  RETURN v_n;
END $$;

CREATE OR REPLACE FUNCTION public.d10_frequency_tick_v1()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, private AS $$
DECLARE v_pending integer := public.d10_frequency_pending_v1();
BEGIN
  IF v_pending = 0 THEN RETURN jsonb_build_object('ok', true, 'pending', 0); END IF;
  RETURN jsonb_build_object('ok', true, 'pending', v_pending,
    'called', public.d10_synonym_bm_call_edge_v1('frequency-level-worker', jsonb_build_object('reason', 'cron')));
END $$;

REVOKE ALL ON FUNCTION private.d10_is_main_homograph_v1(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.d10_zipf_band_v1(numeric) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.d10_band_shift_v1(text, integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION private.d10_subtitles_offset_v1() FROM PUBLIC;
REVOKE ALL ON FUNCTION private.d10_entity_level_compute_v1(uuid, uuid, numeric) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.d10_frequency_enqueue_job_v1(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.d10_frequency_pending_v1() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.d10_frequency_lease_v1(integer, uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.d10_frequency_record_v1(jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.d10_entity_level_recompute_v1(integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.d10_frequency_tick_v1() FROM PUBLIC;
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    EXECUTE 'REVOKE ALL ON FUNCTION public.d10_frequency_enqueue_job_v1(uuid) FROM anon, authenticated';
    EXECUTE 'REVOKE ALL ON FUNCTION public.d10_frequency_pending_v1() FROM anon, authenticated';
    EXECUTE 'REVOKE ALL ON FUNCTION public.d10_frequency_lease_v1(integer, uuid) FROM anon, authenticated';
    EXECUTE 'REVOKE ALL ON FUNCTION public.d10_frequency_record_v1(jsonb) FROM anon, authenticated';
    EXECUTE 'REVOKE ALL ON FUNCTION public.d10_entity_level_recompute_v1(integer) FROM anon, authenticated';
    EXECUTE 'REVOKE ALL ON FUNCTION public.d10_frequency_tick_v1() FROM anon, authenticated';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.d10_frequency_enqueue_job_v1(uuid) TO service_role';
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.d10_frequency_pending_v1() TO service_role';
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.d10_frequency_lease_v1(integer, uuid) TO service_role';
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.d10_frequency_record_v1(jsonb) TO service_role';
  END IF;
  IF to_regprocedure('cron.schedule(text,text,text)') IS NOT NULL THEN
    PERFORM cron.schedule('d10-frequency-tick', '*/5 * * * *', 'select public.d10_frequency_tick_v1();');
  END IF;
END $$;

COMMIT;
