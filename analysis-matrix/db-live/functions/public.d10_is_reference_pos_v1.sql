-- live definition (pg_get_functiondef), overloads: 1

-- args: p_pos text
CREATE OR REPLACE FUNCTION public.d10_is_reference_pos_v1(p_pos text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
 SELECT (regexp_split_to_array(lower(regexp_replace(btrim(coalesce(p_pos,'')),'[.:;,]+$','','g')),'[_[:space:]-]+'))[1]
 IN ('subjunction','subjunksjon','subj','conjunction','konjunksjon','konj',
 'preposition','preposisjon','prep','determiner','determinativ','det',
 'pronoun','pronomen','pron','numeral','tallord','number',
 'прийменник','займенник','сполучник','числівник');
$function$
