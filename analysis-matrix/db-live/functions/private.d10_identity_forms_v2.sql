-- live definition (pg_get_functiondef), overloads: 1

-- args: p_id uuid
CREATE OR REPLACE FUNCTION private.d10_identity_forms_v2(p_id uuid)
 RETURNS text[]
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
 SELECT coalesce(array_agg(DISTINCT lower(btrim(v))),'{}') FROM(
  SELECT unnest(d.primary_values||d.alternative_values) v FROM public.lexeme_form_display_v2 d WHERE d.lexeme_id=p_id AND d.dictionary_code='bm'
  UNION ALL SELECT unnest(n.primary_values||n.alternative_values) FROM public.lexeme_naob_forms_v1 n WHERE n.lexeme_id=p_id
 ) f;
$function$
