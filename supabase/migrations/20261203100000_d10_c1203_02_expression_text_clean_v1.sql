-- C-1203-02 (B): the text of an expression in expression_catalog is stored without leading, trailing or double spaces
-- and without no-break spaces (found 03.12.2026: 13 rows such as «godt og vel », «gripe til »; the last one created 01.12).
-- A separate BEFORE trigger, not an extension of expression_catalog_before_write: Postgres runs BEFORE triggers in
-- name order, and d10_expr_category_before_insert_v1 (category rule by lemma) and expression_catalog_frequency_cefr_trigger
-- (frequency by lemma) run BEFORE trg_expression_catalog_before_write, so the cleaning has to come first ("a0_" sorts
-- before "d10_"). The key (normalized_key) is not touched. Existing rows are cleaned by a separate, checked script (919).
CREATE OR REPLACE FUNCTION private.d10_expression_text_clean_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
BEGIN
  IF NEW.lemma IS NOT NULL THEN
    NEW.lemma := btrim(regexp_replace(replace(NEW.lemma, chr(160), ' '), '\s+', ' ', 'g'));
  END IF;
  IF NEW.display_form IS NOT NULL THEN
    NEW.display_form := btrim(regexp_replace(replace(NEW.display_form, chr(160), ' '), '\s+', ' ', 'g'));
  END IF;
  RETURN NEW;
END
$function$;

DROP TRIGGER IF EXISTS a0_d10_expression_text_clean_v1 ON public.expression_catalog;
CREATE TRIGGER a0_d10_expression_text_clean_v1
  BEFORE INSERT OR UPDATE OF lemma, display_form ON public.expression_catalog
  FOR EACH ROW EXECUTE FUNCTION private.d10_expression_text_clean_v1();

-- Check 1 (inside the migration, rolled back): a write with stray spaces comes out clean; all other triggers see the cleaned text.
DO $probe$
DECLARE v_ok boolean;
BEGIN
  BEGIN
    UPDATE public.expression_catalog
       SET lemma = lemma || '  ', display_form = ' ' || coalesce(display_form, lemma)
     WHERE id = (SELECT id FROM public.expression_catalog WHERE lemma = btrim(lemma) ORDER BY id LIMIT 1)
    RETURNING (lemma = btrim(lemma) AND display_form = btrim(display_form)) INTO v_ok;
    RAISE EXCEPTION 'c1203_probe %', coalesce(v_ok::text, 'null');
  EXCEPTION WHEN raise_exception THEN
    IF sqlerrm <> 'c1203_probe true' THEN
      RAISE EXCEPTION 'C120302_TRIGGER_PROBE_FAILED: %', sqlerrm;
    END IF;
  END;
END
$probe$;

-- Check 2: the new trigger is the first BEFORE row trigger of the table; rows still waiting for the one-time cleanup.
SELECT 'first BEFORE trigger' AS part,
       (SELECT tgname FROM pg_trigger WHERE tgrelid = 'public.expression_catalog'::regclass AND NOT tgisinternal
          AND (tgtype & 3) = 3 ORDER BY tgname LIMIT 1) AS detail
UNION ALL
SELECT 'rows with stray spaces (cleaned by 919)',
       count(*)::text FROM public.expression_catalog
 WHERE lemma <> btrim(regexp_replace(replace(lemma, chr(160), ' '), '\s+', ' ', 'g'));
