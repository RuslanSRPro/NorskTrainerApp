-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lemma text, p_sense text
CREATE OR REPLACE FUNCTION public.d10_synonym_sense_key_v1(p_lemma text, p_sense text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
  SELECT CASE WHEN btrim(coalesce(p_sense, '')) = '' THEN NULL
              ELSE md5(lower(btrim(coalesce(p_lemma, ''))) || '|' || btrim(p_sense)) END;
$function$
