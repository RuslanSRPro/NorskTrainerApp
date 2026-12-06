-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION private.d10_subtitles_offset_v1()
 RETURNS numeric
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'private'
AS $function$
  SELECT CASE WHEN count(*) >= 30 THEN percentile_cont(0.5) WITHIN GROUP (ORDER BY a.zipf - s.zipf)::numeric END
  FROM private.d10_entity_frequency_v1 a
  JOIN private.d10_entity_frequency_v1 s ON s.lexeme_id = a.lexeme_id AND s.source = 'opensubtitles_2018'
  WHERE a.source = 'nb_ngram_avis' AND a.lexeme_id IS NOT NULL AND a.zipf IS NOT NULL AND s.zipf IS NOT NULL
$function$
