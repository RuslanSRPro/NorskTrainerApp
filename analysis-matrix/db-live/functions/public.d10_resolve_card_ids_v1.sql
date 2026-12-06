-- live definition (pg_get_functiondef), overloads: 1

-- args: p_ids uuid[]
CREATE OR REPLACE FUNCTION public.d10_resolve_card_ids_v1(p_ids uuid[])
 RETURNS TABLE(requested_id uuid, canonical_id uuid)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
BEGIN
 IF cardinality(p_ids)>200 OR array_position(p_ids,NULL) IS NOT NULL THEN RAISE EXCEPTION 'EXPLICIT_CARD_IDS_REQUIRED'; END IF;
 RETURN QUERY SELECT i,private.d10_canonical_card_id_v1(i) FROM unnest(p_ids) i;
END $function$
