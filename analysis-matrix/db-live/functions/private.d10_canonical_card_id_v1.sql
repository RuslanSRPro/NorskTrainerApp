-- live definition (pg_get_functiondef), overloads: 1

-- args: p_id uuid
CREATE OR REPLACE FUNCTION private.d10_canonical_card_id_v1(p_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE v uuid:=p_id; n uuid; seen uuid[]:='{}';
BEGIN
 LOOP
  IF v=ANY(seen) OR cardinality(seen)>=32 THEN RAISE EXCEPTION 'DUPLICATE_IDENTITY_CYCLE'; END IF;
  seen:=array_append(seen,v);
  SELECT k.visible_lexeme_id INTO n FROM private.d10_lexeme_merge_links_v1 k
   WHERE k.hidden_lexeme_id=v AND k.reason='confirmed_unit_duplicate' AND k.state='hidden';
  IF NOT FOUND THEN RETURN v; END IF;
  v:=n;
 END LOOP;
END $function$
