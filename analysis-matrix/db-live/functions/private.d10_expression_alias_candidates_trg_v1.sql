-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION private.d10_expression_alias_candidates_trg_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE k text; target uuid; r record; result jsonb;
BEGIN
 IF NEW.pos='expression' AND coalesce(NEW.homograph_key,'')='' THEN
  k:=public.d10_expression_lemma_identity_v1(NEW.lemma);
  SELECT private.d10_canonical_card_id_v1(e.lexeme_id) INTO target FROM public.expression_catalog e
   WHERE e.normalized_key=k AND e.lexeme_id IS NOT NULL LIMIT 1;
  IF target IS NULL THEN RETURN NEW; END IF;
  FOR r IN SELECT l.id FROM public.lexemes l WHERE l.pos='expression' AND coalesce(l.homograph_key,'')=''
   AND public.d10_expression_lemma_identity_v1(l.lemma)=k AND l.id<>target
   AND private.d10_canonical_card_id_v1(l.id)=l.id ORDER BY l.created_at,l.id LIMIT 20
  LOOP
   INSERT INTO private.d10_expression_alias_candidates_v1(alias_lexeme_id,canonical_lexeme_id,identity_key,reason,evidence)
    VALUES(r.id,target,k,'whole_expression_identity',jsonb_build_object('source_independent',true,'automatic_delete',false))
   ON CONFLICT(alias_lexeme_id) DO UPDATE SET canonical_lexeme_id=excluded.canonical_lexeme_id,last_seen_at=now()
    WHERE d10_expression_alias_candidates_v1.state<>'confirmed_hidden';
   result:=public.d10_hide_confirmed_duplicate_v1(r.id,target);
   IF result->>'action'='needs_manual_review' THEN
    UPDATE private.d10_expression_alias_candidates_v1 SET reason=result->>'reason',evidence=evidence||result,last_seen_at=now() WHERE alias_lexeme_id=r.id;
   END IF;
  END LOOP;
 END IF;
 RETURN NEW;
END $function$
