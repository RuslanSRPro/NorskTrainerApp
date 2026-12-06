-- live definition (pg_get_functiondef), overloads: 1

-- args: p_entity_id uuid, p_kind text
CREATE OR REPLACE FUNCTION public.d10_duplicate_content_candidates_v2(p_entity_id uuid, p_kind text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE main_id uuid; result jsonb:='[]'; k record; proof jsonb;
BEGIN
 IF p_kind NOT IN ('lexeme','expression') THEN RAISE EXCEPTION 'invalid kind';END IF;
 IF p_kind='expression' THEN SELECT lexeme_id INTO main_id FROM public.expression_catalog WHERE id=p_entity_id;
 ELSE main_id:=p_entity_id;END IF;
 IF main_id IS NULL THEN RETURN result;END IF;
 FOR k IN SELECT l.hidden_lexeme_id FROM private.d10_lexeme_merge_links_v1 l
  WHERE l.visible_lexeme_id=main_id AND l.state='hidden' AND l.reason='confirmed_unit_duplicate'
  ORDER BY l.hidden_lexeme_id LIMIT 20 LOOP
   proof:=private.d10_card_identity_proof_v1(k.hidden_lexeme_id,main_id);
   IF coalesce((proof->>'ok')::boolean,false) AND proof->>'rule'<>'R4' THEN
    result:=result||jsonb_build_array(private.d10_duplicate_content_inventory_v2(k.hidden_lexeme_id)||jsonb_build_object('proof',proof));
   END IF;
 END LOOP;
 RETURN result;
END $function$
