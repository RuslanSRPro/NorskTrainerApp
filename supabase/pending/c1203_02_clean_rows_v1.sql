-- 919_c1203_02_clean_rows_v1.sql  (03.12.2026)  C-1203-02 (B): one-time cleanup of stray spaces in expression_catalog
-- Run AFTER 918 (trigger) and after reading the result of 917. All or nothing: the DO block stops with an error and
-- changes nothing when any check fails. Side effects (expected): the synonym links and the family 360 counts of the
-- cleaned rows are refreshed by the existing triggers (numbers in 917).
-- Checks: same ids, same keys, same lexeme links, every lemma and display_form clean, row count between 1 and 40.
DO $clean$
DECLARE v_n integer; v_bad integer; v_cand integer;
BEGIN
  CREATE TEMP TABLE c1203_rows ON COMMIT DROP AS
    SELECT e.id, e.normalized_key, e.lexeme_id
    FROM public.expression_catalog e
    WHERE e.lemma <> btrim(regexp_replace(replace(e.lemma, chr(160), ' '), '\s+', ' ', 'g'))
       OR e.display_form <> btrim(regexp_replace(replace(e.display_form, chr(160), ' '), '\s+', ' ', 'g'));
  SELECT count(*) INTO v_n FROM c1203_rows;
  IF v_n < 1 OR v_n > 40 THEN RAISE EXCEPTION 'C120302_UNEXPECTED_ROW_COUNT: %', v_n; END IF;

  UPDATE public.expression_catalog e
     SET lemma = btrim(regexp_replace(replace(e.lemma, chr(160), ' '), '\s+', ' ', 'g')),
         display_form = btrim(regexp_replace(replace(e.display_form, chr(160), ' '), '\s+', ' ', 'g'))
   WHERE e.id IN (SELECT id FROM c1203_rows);

  SELECT count(*) INTO v_bad
  FROM c1203_rows r JOIN public.expression_catalog e ON e.id = r.id
  WHERE e.normalized_key IS DISTINCT FROM r.normalized_key
     OR e.lexeme_id IS DISTINCT FROM r.lexeme_id
     OR e.lemma <> btrim(regexp_replace(replace(e.lemma, chr(160), ' '), '\s+', ' ', 'g'))
     OR e.display_form <> btrim(regexp_replace(replace(e.display_form, chr(160), ' '), '\s+', ' ', 'g'));
  IF v_bad > 0 OR (SELECT count(*) FROM c1203_rows r JOIN public.expression_catalog e ON e.id = r.id) <> v_n THEN
    RAISE EXCEPTION 'C120302_CLEANUP_CHECK_FAILED: bad=%', v_bad;
  END IF;

  UPDATE public.ordbokene_expression_candidates c
     SET lemma = btrim(regexp_replace(replace(c.lemma, chr(160), ' '), '\s+', ' ', 'g'))
   WHERE c.lemma <> btrim(regexp_replace(replace(c.lemma, chr(160), ' '), '\s+', ' ', 'g'));
  GET DIAGNOSTICS v_cand = ROW_COUNT;
  IF v_cand > 40 THEN RAISE EXCEPTION 'C120302_UNEXPECTED_CANDIDATE_COUNT: %', v_cand; END IF;
END
$clean$;

SELECT 'catalog rows still with stray spaces (expected 0)' AS part, count(*)::text AS detail
FROM public.expression_catalog
WHERE lemma <> btrim(regexp_replace(replace(lemma, chr(160), ' '), '\s+', ' ', 'g'))
   OR display_form <> btrim(regexp_replace(replace(display_form, chr(160), ' '), '\s+', ' ', 'g'))
UNION ALL
SELECT 'candidate rows still with stray spaces (expected 0)', count(*)::text
FROM public.ordbokene_expression_candidates
WHERE lemma <> btrim(regexp_replace(replace(lemma, chr(160), ' '), '\s+', ' ', 'g'));
