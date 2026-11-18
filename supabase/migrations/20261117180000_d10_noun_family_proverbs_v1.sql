-- 20261117180000_d10_noun_family_proverbs_v1.sql
-- C-1117-15 (decided 17.11.2026, variant a): a PROVERB with an own explanation that is bound to a noun is processed
-- with the noun's family (stage 2) without the "noun is the core" check - for a proverb that answer is almost always
-- "no". It becomes its own expression card like any family member; in the Lexeme 360 carousel it is shown only with the
-- setting "show proverbs" (hidden by default), and it is found by search. Nothing is added to learning by itself.
-- Other noun expressions: unchanged (own explanation + the classifier's "core"). Verb roots: unchanged.
-- Guard: stops if the live private.d10_family_member_ok_v1 is not the one of 20261117150000 (whitespace ignored).
BEGIN;

DO $guard$
DECLARE v_key text;
BEGIN
  SELECT md5(regexp_replace(p.prosrc, '\s+', '', 'g')) INTO v_key FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'private' AND p.proname = 'd10_family_member_ok_v1';
  IF v_key IS DISTINCT FROM 'ab08e999015109c6b44132247269f803' THEN
    RAISE EXCEPTION 'BASE_CHANGED: private.d10_family_member_ok_v1 key %', v_key;
  END IF;
END
$guard$;

CREATE OR REPLACE FUNCTION private.d10_family_member_ok_v1(p_root_pos text, p_root_lexeme_id uuid, p_expression_id uuid)
RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public, private AS $$
DECLARE e record;
BEGIN
  IF p_root_pos = 'verb' THEN RETURN true; END IF;
  IF p_root_pos IS DISTINCT FROM 'noun' THEN RETURN false; END IF;
  SELECT x.raw_sources, x.category INTO e FROM public.expression_catalog x WHERE x.id = p_expression_id;
  IF NOT FOUND THEN RETURN false; END IF;
  IF NOT ((e.raw_sources ->> 'source' = 'Ordbokene' AND e.raw_sources ->> 'source_type' = 'sub_article'
           AND nullif(btrim(e.raw_sources ->> 'definition_preview'), '') IS NOT NULL)
       OR (e.raw_sources ->> 'source' = 'NAOB' AND e.raw_sources ->> 'source_type' = 'uttrykk'
           AND jsonb_typeof(e.raw_sources -> 'glosses') = 'array'
           AND EXISTS (SELECT 1 FROM jsonb_array_elements(e.raw_sources -> 'glosses') g
                       WHERE g ->> 'type' = 'direct' AND nullif(btrim(g ->> 'gloss'), '') IS NOT NULL))) THEN
    RETURN false;
  END IF;
  -- C-1117-15: a proverb is processed (its own card; shown in the 360 carousel only with the setting on)
  IF e.category IS NOT DISTINCT FROM 'proverb' THEN RETURN true; END IF;
  RETURN EXISTS (SELECT 1 FROM private.d10_expr_noun_core_v1 c
                 WHERE c.expression_id = p_expression_id AND c.root_lexeme_id = p_root_lexeme_id AND c.is_core);
END $$;

COMMIT;
