-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION private.d10_expression_lemma_identity_trg_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE k text; existing_lemma text;
BEGIN
 IF TG_OP='UPDATE' AND private.d10_canonical_card_id_v1(OLD.id)<>OLD.id THEN RETURN NEW; END IF;
 IF NEW.pos='expression' AND coalesce(NEW.homograph_key,'')='' THEN
  NEW.display_form:=coalesce(nullif(NEW.display_form,''),NEW.lemma);
  k:=public.d10_expression_lemma_identity_v1(NEW.lemma);
  IF TG_OP='UPDATE' AND public.d10_expression_lemma_identity_v1(OLD.lemma)=k THEN
   NEW.lemma:=OLD.lemma; -- normalization must not rename an existing stable ID
  ELSE
   SELECT l.lemma INTO existing_lemma FROM public.lexemes l WHERE l.pos='expression'
    AND coalesce(l.homograph_key,'')='' AND coalesce(l.dictionary_status,'active')='active'
    AND public.d10_expression_lemma_identity_v1(l.lemma)=k AND private.d10_canonical_card_id_v1(l.id)=l.id
   ORDER BY EXISTS(SELECT 1 FROM public.expression_catalog e WHERE e.normalized_key=k AND e.lexeme_id=l.id) DESC,l.created_at,l.id LIMIT 1;
   NEW.lemma:=coalesce(existing_lemma,k);
  END IF;
 END IF;
 RETURN NEW;
END $function$
