-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_ids uuid[]
CREATE OR REPLACE FUNCTION private.synonym_column_enqueue_v1(p_lexeme_ids uuid[])
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
-- D10_synonym_queue_v2 (02.11.2026): append cards to the lexemes.synonyms rebuild queue (append-only, never waits).
  INSERT INTO private.synonym_column_queue_v1(lexeme_id)
  SELECT DISTINCT x FROM unnest(p_lexeme_ids) x WHERE x IS NOT NULL;
$function$
