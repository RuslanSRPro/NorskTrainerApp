-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lemma text, p_pos text
CREATE OR REPLACE FUNCTION private.d10_kelly_cefr_v1(p_lemma text, p_pos text)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  SELECT k.cefr_level FROM public.kelly_import_staging k
  WHERE lower(k.lemma) = lower(p_lemma)
    AND (CASE k.pos_raw WHEN 'v' THEN 'verb' WHEN 'n' THEN 'noun' WHEN 'adj' THEN 'adjective' WHEN 'adv' THEN 'adverb'
         WHEN 'prep' THEN 'preposition' WHEN 'pron' THEN 'pronoun' WHEN 'conj' THEN 'conjunction'
         WHEN 'det' THEN 'determiner' WHEN 'interj' THEN 'interjection' ELSE k.pos_raw END) = p_pos
  ORDER BY k.rank LIMIT 1
$function$
