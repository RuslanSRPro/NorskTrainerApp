-- live definition (pg_get_functiondef), overloads: 1

-- args: p_id uuid
CREATE OR REPLACE FUNCTION private.d10_duplicate_content_inventory_v2(p_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
 SELECT jsonb_build_object('status','requires_current_basis_review','lexeme_id',p_id,
 'translations',coalesce((SELECT jsonb_agg(to_jsonb(t)) FROM public.entity_translations t
   WHERE t.lexeme_id=p_id OR t.expression_id IN(SELECT id FROM public.expression_catalog WHERE lexeme_id=p_id)),'[]'),
 'examples',coalesce((SELECT jsonb_agg(to_jsonb(e)) FROM public.entity_examples e
   WHERE e.lexeme_id=p_id OR e.expression_id IN(SELECT id FROM public.expression_catalog WHERE lexeme_id=p_id)),'[]'),
 'definitions',coalesce((SELECT jsonb_agg(to_jsonb(d)) FROM public.entity_definitions d
   WHERE d.lexeme_id=p_id OR d.expression_id IN(SELECT id FROM public.expression_catalog WHERE lexeme_id=p_id)),'[]'));
$function$
