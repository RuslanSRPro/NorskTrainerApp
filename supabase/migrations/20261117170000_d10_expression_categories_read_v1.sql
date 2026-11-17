-- 20261117170000_d10_expression_categories_read_v1.sql
-- C-1117-12 (agreed 17.11.2026): the app reads the checked category of the expressions shown in Lexeme 360
-- (a proverb is hidden in the family unless the setting "show proverbs" is on). Read only; at most 300 ids.
CREATE OR REPLACE FUNCTION public.get_expression_categories_v1(p_expression_ids uuid[])
RETURNS TABLE(expression_id uuid, category text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT e.id, e.category
  FROM public.expression_catalog e
  WHERE coalesce(cardinality(p_expression_ids), 0) BETWEEN 1 AND 300
    AND e.id = ANY (p_expression_ids)
$$;
REVOKE ALL ON FUNCTION public.get_expression_categories_v1(uuid[]) FROM PUBLIC;
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    EXECUTE 'REVOKE ALL ON FUNCTION public.get_expression_categories_v1(uuid[]) FROM anon';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.get_expression_categories_v1(uuid[]) TO authenticated';
  END IF;
END $$;
