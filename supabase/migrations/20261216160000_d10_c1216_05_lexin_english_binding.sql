-- C-1216-05 / M320: of the Lexin English a card shows only the entries proven to be of its selected sense; the rows stay.
-- Apply BEFORE the workers (they call the two binding functions). Until a card is analysed again it looks as before.
BEGIN;
SET LOCAL lock_timeout = '5s';
DO $check$
DECLARE r record; v text;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.get_canonical_lexeme_translations_v1', 'f0688732802fb8bd57f31456863bfb0a'),
    ('private.d10_english_conflict_v1', 'ab39ff3344840a39cf9f13913a0dbe8c'),
    ('private.d10_problem_cards_chunk_v3', 'c45151a0c14154b4ae2d66d56d9f0158'),
    ('public.get_job_problem_items_v2', 'bcbaacfd57678368f7ca7df0050d7c37'),
    ('private.synonym_card_ready_v1', '3f6cfa4e1fd276846128997f0e026980')) AS w(name, expected) LOOP
    SELECT md5(replace(p.prosrc, E'\r', '')) INTO v FROM pg_proc p JOIN pg_namespace s ON s.oid = p.pronamespace WHERE s.nspname || '.' || p.proname = r.name;
    IF v IS DISTINCT FROM r.expected THEN RAISE EXCEPTION 'C1216_05_BASELINE_DIFFERS: % %', r.name, v; END IF;
  END LOOP;
END $check$;
-- one decision per card: which entries of its Lexin English are of the sense its Ukrainian is made for (lexin-entry-binding.ts)
CREATE TABLE private.d10_lexin_english_binding_v1 (
  entity_id uuid PRIMARY KEY, is_expression boolean NOT NULL, basis_key text NOT NULL, sense_ref text,
  accepted text[] NOT NULL DEFAULT '{}', verdicts jsonb NOT NULL DEFAULT '{}', job_id uuid, decided_at timestamptz NOT NULL DEFAULT now());
ALTER TABLE private.d10_lexin_english_binding_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.d10_lexin_english_binding_v1 FROM PUBLIC, anon, authenticated;
CREATE FUNCTION public.d10_lexin_english_binding_get_v1(p_entity_id uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
  SELECT to_jsonb(b) FROM private.d10_lexin_english_binding_v1 b WHERE b.entity_id = p_entity_id;
$fn$;
CREATE FUNCTION public.d10_lexin_english_binding_put_v1(p_entity_id uuid, p_is_expression boolean, p_binding jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
BEGIN
  IF p_entity_id IS NULL OR coalesce(p_binding ->> 'basis_key', '') = '' OR jsonb_typeof(p_binding -> 'accepted') IS DISTINCT FROM 'array'
     OR jsonb_typeof(p_binding -> 'verdicts') IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'LEXIN_BINDING_INVALID'; END IF;
  -- an accepted entry is an entry of the decision with the verdict «same», nothing else
  IF EXISTS (SELECT 1 FROM jsonb_array_elements_text(p_binding -> 'accepted') a WHERE p_binding -> 'verdicts' -> a ->> 'verdict' IS DISTINCT FROM 'same') THEN
    RAISE EXCEPTION 'LEXIN_BINDING_INVALID: accepted without its verdict'; END IF;
  INSERT INTO private.d10_lexin_english_binding_v1 AS b (entity_id, is_expression, basis_key, sense_ref, accepted, verdicts, job_id)
  VALUES (p_entity_id, p_is_expression, p_binding ->> 'basis_key', p_binding ->> 'sense_ref',
    ARRAY(SELECT jsonb_array_elements_text(p_binding -> 'accepted')), p_binding -> 'verdicts', nullif(p_binding ->> 'job_id', '')::uuid)
  ON CONFLICT (entity_id) DO UPDATE SET is_expression = excluded.is_expression, basis_key = excluded.basis_key, sense_ref = excluded.sense_ref,
    accepted = excluded.accepted, verdicts = excluded.verdicts, job_id = excluded.job_id, decided_at = now();
END $fn$;
REVOKE ALL ON FUNCTION public.d10_lexin_english_binding_get_v1(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.d10_lexin_english_binding_put_v1(uuid, boolean, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_lexin_english_binding_get_v1(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.d10_lexin_english_binding_put_v1(uuid, boolean, jsonb) TO service_role;
CREATE OR REPLACE FUNCTION public.get_canonical_lexeme_translations_v1(p_lexeme_ids uuid[])
 RETURNS TABLE(lexeme_id uuid, language_code text, translation text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public' AS $fn$
  with requested as (
    select distinct requested_id as lexeme_id
    from unnest(coalesce(p_lexeme_ids, '{}'::uuid[])) requested_id
    where requested_id is not null
  ), request_kind as (
    select
      requested.lexeme_id,
      exists (
        select 1
        from public.expression_catalog expression
        where expression.lexeme_id = requested.lexeme_id
      ) as is_expression
    from requested
  ), all_candidates as (
    select
      translation.lexeme_id,
      translation.language_code,
      coalesce(
        nullif(btrim(translation.canonical_translation), ''),
        btrim(translation.translation)
      ) as translation,
      translation.source,
      translation.source_entry_id,
      translation.entry_order,
      translation.sense_rank,
      translation.translation_rank,
      translation.id,
      (translation.expression_id IS NOT NULL AND translation.enrichment_evidence->>'expression_review_version'='d10_expression_review_v2' AND translation.enrichment_evidence->'review'->>'status'='accepted') as current_expression,
      request_kind.is_expression,
      -- C-1117-18: Lexin homograph of the row's entry, and the expression a row belongs to (null for a word row)
      translation.source_homograph,
      translation.enrichment_evidence #>> '{review,retained_language_conflict,entry_id}' as other_sense_entry,   -- C-1216-05
      null::uuid as cand_expression_id
    from public.entity_translations translation
    join request_kind on request_kind.lexeme_id = translation.lexeme_id
    where translation.expression_id is null
      and translation.language_code in ('uk', 'en')
      and translation.translation_type in ('primary', 'expression_primary')
      and nullif(btrim(translation.translation), '') is not null

    union all

    select
      expression.lexeme_id,
      translation.language_code,
      coalesce(
        nullif(btrim(translation.canonical_translation), ''),
        btrim(translation.translation)
      ) as translation,
      translation.source,
      translation.source_entry_id,
      translation.entry_order,
      translation.sense_rank,
      translation.translation_rank,
      translation.id,
      (translation.expression_id IS NOT NULL AND translation.enrichment_evidence->>'expression_review_version'='d10_expression_review_v2' AND translation.enrichment_evidence->'review'->>'status'='accepted') as current_expression,
      true as is_expression,
      translation.source_homograph,
      translation.enrichment_evidence #>> '{review,retained_language_conflict,entry_id}' as other_sense_entry,   -- C-1216-05
      translation.expression_id as cand_expression_id
    from public.expression_catalog expression
    join requested on requested.lexeme_id = expression.lexeme_id
    join public.entity_translations translation
      on translation.expression_id = expression.id
    where translation.lexeme_id is null
      and translation.language_code in ('uk', 'en')
      and translation.translation_type in ('primary', 'expression_primary')
      and nullif(btrim(translation.translation), '') is not null
  ), candidates as (
    -- D10 28.10.2026 (agreed): an AI translation is shown only while the
    -- entity has NO dictionary translation (Lexin / manual) in that language.
    -- An AI row made before Lexin found the word stays in the database, but
    -- it is no longer appended to the Lexin translations (komme: "come, to
    -- come"; bar IV: "хвоя, гілки та хмиз хвойних дерев"). The marker "≈"
    -- (get_lexeme_translation_approx_v1) already follows the same rule.
    select all_candidates.*
    from all_candidates
    where (all_candidates.source is distinct from 'ai_fallback'
      OR (NOT EXISTS(select 1 from all_candidates other
            where other.lexeme_id=all_candidates.lexeme_id and other.language_code=all_candidates.language_code
              and other.source is distinct from 'ai_fallback')
          AND (all_candidates.current_expression OR NOT EXISTS(select 1 from all_candidates newer
            where newer.lexeme_id=all_candidates.lexeme_id and newer.language_code=all_candidates.language_code
              and newer.current_expression))))
      -- C-1216-05 (decided 16.12.2026): the Ukrainian is made by AI for one sense (Lexin has none) - of the Lexin English only
      -- the entries proven to be of that sense are shown: not an entry the binding of the card did not accept, not one the
      -- review found to be of another sense. No binding yet: as before. The rows stay in the table.
      AND NOT (all_candidates.language_code = 'en' AND all_candidates.source = 'lexin'
        AND NOT EXISTS (select 1 from all_candidates uk where uk.lexeme_id = all_candidates.lexeme_id and uk.language_code = 'uk'
              and uk.source is distinct from 'ai_fallback')
        AND (EXISTS (select 1 from private.d10_lexin_english_binding_v1 b
               where b.entity_id = coalesce(all_candidates.cand_expression_id, all_candidates.lexeme_id)
                 and NOT (coalesce(all_candidates.source_entry_id::text, '') = ANY (b.accepted)))
          OR EXISTS (select 1 from all_candidates uk where uk.lexeme_id = all_candidates.lexeme_id and uk.language_code = 'uk'
               and uk.source = 'ai_fallback' and uk.translation_rank = 1 and uk.other_sense_entry = all_candidates.source_entry_id::text)))
  ), lexin_entries as (
    -- C-1117-18 (main sense of the card): the Lexin entries of each card with their order and homograph
    select c.lexeme_id, c.cand_expression_id, c.source_entry_id::text as entry_id,
      min(c.entry_order) as entry_order, max(c.source_homograph) as hom
    from candidates c
    where c.source = 'lexin' and c.source_entry_id is not null
    group by c.lexeme_id, c.cand_expression_id, c.source_entry_id::text
  ), lexin_first as (
    select distinct on (e.lexeme_id, e.cand_expression_id) e.lexeme_id, e.cand_expression_id, e.entry_id, e.hom
    from lexin_entries e
    order by e.lexeme_id, e.cand_expression_id, e.entry_order nulls last, e.entry_id
  ), lexin_pinned as (
    -- the pinned main entry (private.d10_card_main_sense_v1), when it is still one of the card's entries; its
    -- homograph is the one the worker decided (by the card's forms) - null = not decided, nothing is filtered
    select e.lexeme_id, e.cand_expression_id, e.entry_id, pin.homograph as hom
    from lexin_entries e
    join private.d10_card_main_sense_v1 pin
      on pin.source = 'lexin' and pin.main_ref = e.entry_id
     and ((e.cand_expression_id is null and pin.lexeme_id = e.lexeme_id)
          or (e.cand_expression_id is not null and pin.expression_id = e.cand_expression_id))
  ), lexin_main as (
    select f.lexeme_id, f.cand_expression_id, coalesce(p.entry_id, f.entry_id) as entry_id, p.hom as hom
    from lexin_first f
    left join lexin_pinned p on p.lexeme_id = f.lexeme_id and p.cand_expression_id is not distinct from f.cand_expression_id
  ), candidates_main as (
    -- the main entry first; entries of ANOTHER homograph (Lexin hom-N) are another word and are not shown
    select c.*, (c.source = 'lexin' and c.source_entry_id::text = m.entry_id) as is_main
    from candidates c
    left join lexin_main m on m.lexeme_id = c.lexeme_id and m.cand_expression_id is not distinct from c.cand_expression_id
    where not (c.source = 'lexin' and c.source_homograph is not null and m.hom is not null
               and c.source_homograph <> m.hom)
  ), article_ranked as (
    select
      candidates.*,
      row_number() over (
        partition by
          candidates.lexeme_id,
          candidates.language_code,
          candidates.source,
          coalesce(
            candidates.source_entry_id::text,
            case
              when candidates.source in ('ai_fallback', 'manual_verified')
                then candidates.source
              else candidates.id::text
            end
          )
        order by
          case when nullif(btrim(candidates.translation), '') is null then 1 else 0 end,
          coalesce(candidates.sense_rank, 999),
          coalesce(candidates.translation_rank, 999),
          candidates.id
      ) as article_rank
    from candidates_main candidates
  ), article_winners as (
    select *
    from article_ranked
    where article_rank = 1
  ), deduplicated as (
    select
      article_winners.*,
      row_number() over (
        partition by
          article_winners.lexeme_id,
          article_winners.language_code,
          lower(btrim(article_winners.translation))
        order by
          case lower(coalesce(article_winners.source, ''))
            when 'manual_verified' then 1
            when 'lexin' then 2
            when 'ai_fallback' then 3
            else 9
          end,
          coalesce(article_winners.entry_order, 999999),
          coalesce(article_winners.sense_rank, 999),
          coalesce(article_winners.translation_rank, 999),
          article_winners.id
      ) as duplicate_rank
    from article_winners
  ), display_ranked as (
    select
      deduplicated.*,
      row_number() over (
        partition by deduplicated.lexeme_id, deduplicated.language_code
        order by
          case lower(coalesce(deduplicated.source, ''))
            when 'manual_verified' then 1
            when 'lexin' then 2
            when 'ai_fallback' then 3
            else 9
          end,
          case when deduplicated.is_main then 0 else 1 end,   -- C-1117-18: the card's main sense first
          coalesce(deduplicated.entry_order, 999999),
          coalesce(deduplicated.sense_rank, 999),
          coalesce(deduplicated.translation_rank, 999),
          deduplicated.id
      ) as display_rank
    from deduplicated
    where deduplicated.duplicate_rank = 1
  ), limited as (
    select *
    from display_ranked
    where display_rank <= case
      when is_expression then 1
      when language_code = 'uk' then 3
      else 2
    end
  )
  select
    limited.lexeme_id,
    limited.language_code,
    string_agg(limited.translation, ', ' order by limited.display_rank) as translation
  from limited
  group by limited.lexeme_id, limited.language_code
  order by limited.lexeme_id, limited.language_code;
$fn$;
CREATE OR REPLACE FUNCTION private.d10_english_conflict_v1(p_ids uuid[]) RETURNS TABLE(lexeme_id uuid, detail text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
  WITH t AS MATERIALIZED (
    SELECT t1.lexeme_id AS card, t1.lexeme_id AS entity, t1.* FROM public.entity_translations t1
    WHERE t1.lexeme_id = ANY (p_ids) AND t1.expression_id IS NULL AND t1.translation_type IN ('primary', 'expression_primary')
    UNION ALL
    SELECT x.lexeme_id, x.id, t2.* FROM public.expression_catalog x JOIN public.entity_translations t2 ON t2.expression_id = x.id
    WHERE x.lexeme_id = ANY (p_ids) AND t2.lexeme_id IS NULL AND t2.translation_type IN ('primary', 'expression_primary')),
  k AS MATERIALIZED (
    SELECT DISTINCT ON (t.card) t.card, t.entity, t.enrichment_evidence #> '{review,retained_language_conflict}' AS c FROM t
    WHERE t.language_code = 'uk' AND t.source = 'ai_fallback' AND t.translation_rank = 1
      AND t.enrichment_evidence #>> '{review,status}' = 'accepted'
      AND NOT EXISTS (SELECT 1 FROM t o WHERE o.card = t.card AND o.language_code = 'uk' AND o.source <> 'ai_fallback')
    ORDER BY t.card, t.updated_at DESC),
  -- C-1216-05: every Lexin English of these cards with the reason why it is not shown (null = it is shown)
  en AS MATERIALIZED (
    SELECT k.card, o.source_entry_id::text AS entry, string_agg(o.translation, ', ' ORDER BY o.sense_rank, o.translation_rank) AS words,
      CASE WHEN k.c ->> 'entry_id' = o.source_entry_id::text THEN coalesce(k.c ->> 'reason', 'other sense')
           WHEN b.entity_id IS NOT NULL AND NOT (o.source_entry_id::text = ANY (b.accepted))
             THEN coalesce(nullif(b.verdicts -> o.source_entry_id::text ->> 'reason', ''), 'not proven') END AS why
    FROM k JOIN t o ON o.card = k.card AND o.language_code = 'en' AND o.source = 'lexin'
    LEFT JOIN private.d10_lexin_english_binding_v1 b ON b.entity_id = k.entity
    GROUP BY k.card, k.c, b.entity_id, b.accepted, b.verdicts, o.source_entry_id)
  SELECT en.card, string_agg('«' || en.words || '» (Lexin ' || coalesce(en.entry, '-') || ') - ' || left(en.why, 200), '; ' ORDER BY en.entry)
  FROM en GROUP BY en.card
  HAVING bool_and(en.why IS NOT NULL)
    AND NOT EXISTS (SELECT 1 FROM t m WHERE m.card = en.card AND m.language_code = 'en' AND m.source NOT IN ('lexin', 'ai_fallback'));
$fn$;
CREATE OR REPLACE FUNCTION private.d10_problem_cards_chunk_v3(p_ids uuid[])
 RETURNS TABLE(lexeme_id uuid, lemma text, pos text, display_form text, homograph_key text, missing_translation boolean, missing_example boolean, review_reason text, legacy boolean, deferred_by_policy boolean, deferred_facets text[], synonym_status text, synonym_checked_at timestamp with time zone, no_translated_example boolean, untranslated_sentences boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
WITH learning AS MATERIALIZED (SELECT l.* FROM public.lexemes l
 WHERE l.id = ANY (p_ids) AND coalesce(l.dictionary_status, 'active') <> 'excluded'),
 translated AS MATERIALIZED (
 SELECT t.lexeme_id,bool_or(t.language_code='uk') uk,bool_or(t.language_code='en') en
 FROM public.get_canonical_lexeme_translations_v1((SELECT coalesce(array_agg(id),'{}'::uuid[]) FROM learning)) t
 WHERE nullif(btrim(t.translation),'') IS NOT NULL GROUP BY t.lexeme_id),
 ex AS MATERIALIZED (
 SELECT q.card_id, lower(btrim(regexp_replace(q.example_text,'[[:space:]]+',' ','g'))) norm,
   bool_or(coalesce(q.translation_uk,'') ~ '[[:alpha:]]') any_uk
 FROM (
   SELECT e.lexeme_id card_id, e.example_text, e.translation_uk
   FROM public.entity_examples e
   WHERE e.lexeme_id IN (SELECT id FROM learning) AND e.expression_id IS NULL AND e.language_code='nb'
     AND e.example_text ~ '[[:alpha:]]' AND e.example_text !~* '^[[:space:]]*(https?://|<)'
   UNION ALL
   SELECT x.lexeme_id, e.example_text, e.translation_uk
   FROM public.entity_examples e JOIN public.expression_catalog x ON x.id = e.expression_id
   WHERE x.lexeme_id IN (SELECT id FROM learning) AND e.language_code='nb'
     AND e.example_text ~ '[[:alpha:]]' AND e.example_text !~* '^[[:space:]]*(https?://|<)') q
 GROUP BY 1, 2),
 cards AS MATERIALIZED (
 SELECT l.*,NOT(coalesce(tr.uk,false) AND coalesce(tr.en,false)) missing_translation,coalesce(tr.uk,false) has_uk,
 coalesce(s.sentences,0) = 0 missing_example,
 coalesce(s.sentences,0) > 0 AND coalesce(s.ok_sentences,0) = 0 no_translated_example,
 coalesce(s.ok_sentences,0) > 0 AND coalesce(s.sentences,0) > coalesce(s.ok_sentences,0) untranslated_sentences
 FROM learning l LEFT JOIN translated tr ON tr.lexeme_id=l.id
 LEFT JOIN (SELECT card_id, count(*) sentences, count(*) FILTER (WHERE any_uk) ok_sentences FROM ex GROUP BY card_id) s
   ON s.card_id=l.id),
 base AS MATERIALIZED (
 SELECT c.id lexeme_id,c.lemma,c.pos,c.display_form,coalesce(c.homograph_key,'') homograph_key,
 -- C-1216-05: no English is proven for the sense, the Ukrainian is there: listed with its reason, not as «no translation»
 (c.missing_translation AND NOT (c.has_uk AND ec.lexeme_id IS NOT NULL)) missing_translation,c.missing_example,coalesce(r.reason, CASE WHEN ec.lexeme_id IS NOT NULL THEN 'english_other_sense' END) review_reason,coalesce(c.pos,'unknown')='unknown' legacy,
 d.lexeme_id IS NOT NULL deferred_by_policy,d.facets deferred_facets,
 c.no_translated_example,c.untranslated_sentences
 FROM cards c LEFT JOIN private.d10_ai_review_rejections_v1 r ON r.lexeme_id=c.id
 LEFT JOIN private.d10_deferred_enrichment_v1 d ON d.lexeme_id=c.id
 -- C-1216-02 (R-EN): the Ukrainian is right, the dictionary English beside it is of another sense
 LEFT JOIN private.d10_english_conflict_v1(p_ids) ec ON ec.lexeme_id=c.id
 WHERE c.missing_translation OR c.missing_example OR d.lexeme_id IS NOT NULL
    OR c.no_translated_example OR c.untranslated_sentences OR ec.lexeme_id IS NOT NULL),
 states AS MATERIALIZED (
  -- C-1123-44: two index branches instead of one OR over the whole expression_catalog
  SELECT DISTINCT ON (card_id) card_id,state
  FROM (SELECT s.entity_id card_id, public.d10_synonym_entity_status_v1(s.entity_type,s.entity_id) state
   FROM private.synonym_collection_state_v1 s
   WHERE s.entity_type='lexeme' AND s.entity_id = ANY (p_ids)
   UNION ALL
   SELECT x.lexeme_id, public.d10_synonym_entity_status_v1(s.entity_type,s.entity_id)
   FROM public.expression_catalog x
   JOIN private.synonym_collection_state_v1 s ON s.entity_type='expression' AND s.entity_id=x.id
   WHERE x.lexeme_id = ANY (p_ids)) q
  WHERE card_id IS NOT NULL
  ORDER BY card_id,CASE state->>'status' WHEN 'error' THEN 0 WHEN 'waiting' THEN 1 WHEN 'deferred' THEN 2 ELSE 3 END,
   state->>'checked_at' DESC NULLS LAST
 ), ids AS (
  SELECT b.lexeme_id id FROM base b UNION SELECT card_id FROM states WHERE state->>'status' IN ('error','waiting','deferred')
 )
 SELECT l.id,l.lemma,l.pos,l.display_form,coalesce(l.homograph_key,''),
  coalesce(b.missing_translation,false),coalesce(b.missing_example,false),b.review_reason,coalesce(b.legacy,false),
  coalesce(b.deferred_by_policy,false),b.deferred_facets,s.state->>'status',(s.state->>'checked_at')::timestamptz,
  coalesce(b.no_translated_example,false),coalesce(b.untranslated_sentences,false)
 FROM ids JOIN public.lexemes l ON l.id=ids.id LEFT JOIN base b ON b.lexeme_id=l.id LEFT JOIN states s ON s.card_id=l.id
 WHERE coalesce(l.dictionary_status, 'active') <> 'excluded'
$fn$;
CREATE OR REPLACE FUNCTION public.get_job_problem_items_v2(p_job_id uuid)
RETURNS TABLE(lemma text, kind text, reason text, detail text, lexeme_id uuid, is_final boolean)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, private AS $fn$
#variable_conflict use_column
BEGIN
  RETURN QUERY
  WITH r AS MATERIALIZED (SELECT * FROM public.get_job_problem_items_v1(p_job_id)),
  parked AS MATERIALIZED (
    SELECT lower(btrim(c.target_text)) AS t, min(c.target_text) AS txt,
           CASE WHEN bool_or(c.target_kind = 'expression') THEN 'expression' ELSE 'word' END AS k,
           min(c.verification_evidence ->> 'stage2_unfinished_reason') AS why
    FROM public.synonym_candidate_queue c
    WHERE c.source_job_id = p_job_id AND c.dispatch_status = 'not_dispatchable'
      AND c.verification_evidence ? 'stage2_unfinished'
    GROUP BY 1),
  -- C-1201-12: items of a FINISHED job that never left source_checks (promotion did not run for them)
  stuck AS MATERIALIZED (
    SELECT i.normalized_lemma AS lem, CASE WHEN i.match_type = 'expression' THEN 'expression' ELSE 'word' END AS k
    FROM public.lexeme_processing_items i JOIN public.lexeme_processing_jobs jb ON jb.id = i.job_id
    WHERE i.job_id = p_job_id AND i.current_stage = 'source_checks'
      AND jb.status IN ('completed', 'needs_manual_review')),
  -- C-1201-12: a skipped orchestrator stage (or its light mode) of this job
  skipped AS MATERIALIZED (
    SELECT key AS k FROM public.pipeline_supervisor_state s, jsonb_object_keys(coalesce(s.enrichment_offsets, '{}'::jsonb)) key
    WHERE s.job_id = p_job_id AND key IN ('__d10_orchestrator_skipped_v2__', '__d10_orchestrator_light_v2__')
      AND s.enrichment_offsets ->> key = '1'),
  x AS (
    SELECT r.lemma, r.kind, r.reason, r.detail, r.lexeme_id FROM r
    WHERE NOT (r.reason IN ('synonym_not_found', 'synonym_unfinished')
               AND lower(btrim(r.lemma)) IN (SELECT parked.t FROM parked))
      -- C-1216-05: the hidden English is reported once, with its reason
      AND NOT (r.reason = 'no_translation_en' AND r.lexeme_id IN (SELECT g.lexeme_id FROM private.d10_english_conflict_v1(
        ARRAY(SELECT q.lexeme_id FROM r q WHERE q.reason = 'no_translation_en' AND q.lexeme_id IS NOT NULL)) g))
    UNION ALL
    SELECT parked.txt, parked.k, 'synonym_unfinished', parked.why, NULL::uuid FROM parked
    UNION ALL
    SELECT stuck.lem, stuck.k, 'not_processed', 'promotion_not_run', NULL::uuid FROM stuck
    UNION ALL
    SELECT '—', 'step', 'step_skipped', skipped.k, NULL::uuid FROM skipped
    UNION ALL
    -- C-1216-02 (R-EN): the Ukrainian is confirmed, the dictionary English of the card is of another sense
    SELECT l.lemma, CASE WHEN l.pos = 'expression' THEN 'expression' ELSE 'word' END, 'english_other_sense', ec.detail, ec.lexeme_id
    FROM private.d10_english_conflict_v1(ARRAY(
      SELECT DISTINCT coalesce(i.lexeme_id, e.lexeme_id) FROM public.lexeme_processing_items i
      LEFT JOIN public.expression_catalog e ON e.id = i.expression_id
      WHERE i.job_id = p_job_id AND coalesce(i.lexeme_id, e.lexeme_id) IS NOT NULL)) ec
    JOIN public.lexemes l ON l.id = ec.lexeme_id),
  roots AS (
    SELECT DISTINCT x.lexeme_id AS card FROM x
    WHERE x.lexeme_id IS NOT NULL AND x.reason <> 'example_reserve' AND public.d10_problem_is_final_v1(x.reason, x.detail)
    UNION
    SELECT rr.lexeme_id FROM private.d10_ai_review_rejections_v1 rr
    WHERE rr.job_id = p_job_id AND public.d10_problem_is_final_v1(rr.reason, NULL))
  SELECT x.lemma, x.kind, x.reason, x.detail, x.lexeme_id,
         public.d10_problem_is_final_v1(x.reason, x.detail)
         OR (x.reason IN ('no_translation', 'no_translation_en', 'no_example', 'example_no_translation')
             AND coalesce(x.detail, '') NOT LIKE 'reference card:%'
             AND EXISTS (SELECT 1 FROM roots WHERE roots.card = x.lexeme_id))
  FROM x ORDER BY x.reason, x.lemma;
END $fn$;
CREATE OR REPLACE FUNCTION private.synonym_card_ready_v1(t text, i uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
 WITH card AS (
 SELECT l.* FROM public.lexemes l WHERE l.id=CASE WHEN t='expression' THEN
 (SELECT x.lexeme_id FROM public.expression_catalog x WHERE x.id=i) ELSE i END)
 SELECT EXISTS(SELECT 1 FROM card c WHERE c.dictionary_status IS DISTINCT FROM 'excluded'
 AND c.verification_status IN ('multi_source','usage_verified','authoritative','verified','source_verified','multi_source_verified')
 AND NOT EXISTS(SELECT 1 FROM private.d10_ai_review_rejections_v1 r WHERE r.lexeme_id=c.id)
 -- C-1216-05: a confirmed Ukrainian whose Lexin English is of another sense (hidden, listed) is a ready card without English
 AND (SELECT count(DISTINCT language_code) + (CASE WHEN bool_or(language_code='uk') AND EXISTS(SELECT 1 FROM private.d10_english_conflict_v1(ARRAY[c.id])) THEN 1 ELSE 0 END) >= 2
 FROM public.get_canonical_lexeme_translations_v1(ARRAY[c.id])
 WHERE language_code IN ('uk','en') AND nullif(btrim(translation),'') IS NOT NULL))
$fn$;
COMMIT;
