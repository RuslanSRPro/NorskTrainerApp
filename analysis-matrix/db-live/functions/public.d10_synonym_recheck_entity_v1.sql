-- live definition (pg_get_functiondef), overloads: 1

-- args: p_entity_type text, p_entity_id uuid, p_force_ai boolean
CREATE OR REPLACE FUNCTION public.d10_synonym_recheck_entity_v1(p_entity_type text, p_entity_id uuid, p_force_ai boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE r record; n integer:=0;
BEGIN
 IF p_entity_type NOT IN ('lexeme','expression') THEN RAISE EXCEPTION 'INVALID_ENTITY_TYPE'; END IF;
 FOR r IN SELECT DISTINCT c.id FROM public.synonym_candidate_queue c
 WHERE c.source_active AND (c.source_entity_type=p_entity_type AND c.source_entity_id=p_entity_id
  OR EXISTS(SELECT 1 FROM jsonb_array_elements(c.target_entity_ids)e WHERE e->>'entity_type'=p_entity_type AND e->>'id'=p_entity_id::text))
 LOOP
  PERFORM public.d10_synonym_enqueue_refresh_v1(r.id,NULL,'manual_recheck',p_force_ai);
  n:=n+1;
 END LOOP;
 RETURN jsonb_build_object('ok',true,'queued',n,'force_ai',p_force_ai);
END $function$
