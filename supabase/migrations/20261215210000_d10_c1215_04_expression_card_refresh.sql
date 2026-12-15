-- C-1215-04 / M316: after an expression was written, the fingerprint of the translation its card shows is refreshed too.
-- Live: gå over styr, job 8c226662 - the translation was published, its example was refused with AI_BASIS_CHANGED.
-- Independent of the workers: may be applied before or after them.
BEGIN;
SET LOCAL lock_timeout = '5s';
DO $check$
DECLARE v text;
BEGIN
  SELECT md5(replace(prosrc, E'\r', '')) INTO v FROM pg_proc WHERE oid = 'private.d10_basis_refreshed_v1(jsonb,uuid,uuid)'::regprocedure;
  IF v IS DISTINCT FROM 'f0fdb7b5888909124256898e1b06e30d' THEN RAISE EXCEPTION 'C1215_04_BASELINE_DIFFERS: d10_basis_refreshed_v1 %', v; END IF;
END $check$;
CREATE OR REPLACE FUNCTION private.d10_basis_refreshed_v1(p_manifest jsonb, p_lexeme_id uuid, p_expression_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_build_object('kind', x ->> 'kind', 'args', x -> 'args',
    'fp', md5(private.d10_basis_rows_v1(x ->> 'kind', x -> 'args')::text)) ORDER BY o), '[]'::jsonb)
  FROM jsonb_array_elements(p_manifest) WITH ORDINALITY AS z(x, o)
  WHERE (x ->> 'kind' IN ('card_ai_content', 'word_card', 'card_translation_basis', 'word_row')
         AND (x -> 'args' ->> 'lexeme_id' = p_lexeme_id::text OR x -> 'args' ->> 'id' = p_lexeme_id::text))
     OR (x ->> 'kind' IN ('card_ai_content', 'card_content') AND x -> 'args' ->> 'expression_id' = p_expression_id::text)
     -- C-1215-04: the translation the card of an EXPRESSION shows is read by the id of its card (lexeme), and a write of the
     -- expression changes it. It was not refreshed: the next write of the same call saw its own write as a foreign change.
     OR (x ->> 'kind' = 'card_translation_basis' AND x -> 'args' ->> 'lexeme_id' =
         (SELECT e.lexeme_id::text FROM public.expression_catalog e WHERE e.id = p_expression_id));
$fn$;
COMMIT;
