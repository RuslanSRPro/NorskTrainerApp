-- live definition (pg_get_functiondef), overloads: 1

-- args: p_text text
CREATE OR REPLACE FUNCTION public.d10_expression_semantic_pos_v1(p_text text)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  WITH words AS (
    SELECT w, n FROM unnest(string_to_array(lower(btrim(regexp_replace(coalesce(p_text, ''), '\\s+', ' ', 'g'))), ' '))
      WITH ORDINALITY AS t(w, n)
    WHERE w <> ''
  ), first_word AS (
    SELECT w FROM words WHERE w NOT IN ('å', 'ikke', 'ikkje') ORDER BY n LIMIT 1
  )
  SELECT CASE WHEN count(DISTINCT l.pos) = 1 THEN min(l.pos) END
  FROM first_word f
  JOIN public.lexemes l ON lower(btrim(l.lemma)) = f.w
  WHERE coalesce(l.homograph_key, '') = '' AND l.pos IN ('verb','noun','adjective','adverb')
    AND coalesce(l.dictionary_status, 'active') <> 'excluded';
$function$
