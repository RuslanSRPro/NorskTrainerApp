-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lemma text, p_sense text
CREATE OR REPLACE FUNCTION public.d10_synonym_label_contexts_v1(p_lemma text, p_sense text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
 SELECT coalesce(jsonb_agg(q.context),'[]'::jsonb) FROM (
  SELECT DISTINCT public.d10_synonym_source_context_v1(g.id) context
  FROM public.synonym_bm_gloss_v1 g JOIN public.lexemes l ON l.id=g.lexeme_id
  WHERE lower(btrim(l.lemma))=lower(btrim(p_lemma)) AND g.gloss_text=p_sense
  ORDER BY 1 LIMIT 8) q WHERE q.context<>'{}'::jsonb
$function$
