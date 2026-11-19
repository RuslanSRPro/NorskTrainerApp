-- C-1119-06 (19.11.2026): fix of C-1119-05. Live check (queries 648 / 649): expressions that start with a verb got no
-- forms of that verb (only "gå", never "går" / "gikk"; "ha blod på hendene" not found), because the lease query
-- looked for the verb card with homograph_key IS NULL, but in the live base the main card has homograph_key = ''
-- (empty text). Now the main card is chosen by private.d10_is_main_homograph_v1 (NULL and '' are the same, as in the
-- level rules). Only public.d10_frequency_lease_v1 is replaced; grants stay.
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
          WHERE vl.pos = 'verb' AND private.d10_is_main_homograph_v1(vl.id)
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

