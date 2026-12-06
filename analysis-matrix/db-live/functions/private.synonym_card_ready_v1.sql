-- live definition (pg_get_functiondef), overloads: 1

-- args: t text, i uuid
CREATE OR REPLACE FUNCTION private.synonym_card_ready_v1(t text, i uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
 WITH card AS (
 SELECT l.* FROM public.lexemes l WHERE l.id=CASE WHEN t='expression' THEN
 (SELECT x.lexeme_id FROM public.expression_catalog x WHERE x.id=i) ELSE i END)
 SELECT EXISTS(SELECT 1 FROM card c WHERE c.dictionary_status IS DISTINCT FROM 'excluded'
 AND c.verification_status IN ('multi_source','usage_verified','authoritative','verified','source_verified','multi_source_verified')
 AND NOT EXISTS(SELECT 1 FROM private.d10_ai_review_rejections_v1 r WHERE r.lexeme_id=c.id)
 AND (SELECT count(DISTINCT language_code)=2 FROM public.get_canonical_lexeme_translations_v1(ARRAY[c.id])
 WHERE language_code IN ('uk','en') AND nullif(btrim(translation),'') IS NOT NULL))
$function$
