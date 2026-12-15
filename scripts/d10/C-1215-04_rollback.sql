-- Rollback of C-1215-04 / M316.
BEGIN;
SET LOCAL lock_timeout = '5s';
CREATE OR REPLACE FUNCTION private.d10_basis_refreshed_v1(p_manifest jsonb, p_lexeme_id uuid, p_expression_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_build_object('kind', x ->> 'kind', 'args', x -> 'args',
    'fp', md5(private.d10_basis_rows_v1(x ->> 'kind', x -> 'args')::text)) ORDER BY o), '[]'::jsonb)
  FROM jsonb_array_elements(p_manifest) WITH ORDINALITY AS z(x, o)
  WHERE (x ->> 'kind' IN ('card_ai_content', 'word_card', 'card_translation_basis', 'word_row')
         AND (x -> 'args' ->> 'lexeme_id' = p_lexeme_id::text OR x -> 'args' ->> 'id' = p_lexeme_id::text))
     OR (x ->> 'kind' IN ('card_ai_content', 'card_content') AND x -> 'args' ->> 'expression_id' = p_expression_id::text);
$fn$;
COMMIT;
