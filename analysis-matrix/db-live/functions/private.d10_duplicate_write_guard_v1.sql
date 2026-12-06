-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION private.d10_duplicate_write_guard_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE v uuid; l public.lexemes%rowtype; key text;
BEGIN
 IF TG_OP='UPDATE' THEN
  v:=private.d10_canonical_card_id_v1(OLD.id);
  IF v<>OLD.id THEN
   NEW.dictionary_status:='excluded';NEW.is_learning_lexeme:=false;
   NEW.dictionary_exclusion_reason:='d10_duplicate_of:'||v;
   NEW.lemma:=OLD.lemma;NEW.pos:=OLD.pos;NEW.homograph_key:=OLD.homograph_key;
  END IF;
  RETURN NEW;
 END IF;
 -- Writes through an already confirmed exact alias reuse its existing target key.
 SELECT k.visible_lexeme_id INTO v FROM private.d10_lexeme_merge_links_v1 k JOIN public.lexemes a ON a.id=k.hidden_lexeme_id
  WHERE k.state='hidden' AND k.reason='confirmed_unit_duplicate' AND a.lemma=NEW.lemma AND a.pos=NEW.pos
    AND coalesce(a.homograph_key,'')=coalesce(NEW.homograph_key,'') LIMIT 1;
 IF v IS NOT NULL THEN SELECT * INTO l FROM public.lexemes WHERE id=private.d10_canonical_card_id_v1(v);NEW.lemma:=l.lemma; END IF;
 IF NEW.pos='expression' AND coalesce(NEW.homograph_key,'')='' THEN
  key:=public.d10_expression_lemma_identity_v1(NEW.lemma);
  PERFORM pg_advisory_xact_lock(hashtextextended('expression-lexeme:'||key,0));
  SELECT x.* INTO l FROM public.lexemes x
  WHERE x.pos='expression' AND coalesce(x.homograph_key,'')='' AND coalesce(x.dictionary_status,'active')='active'
    AND private.d10_canonical_card_id_v1(x.id)=x.id AND public.d10_expression_lemma_identity_v1(x.lemma)=key
  ORDER BY EXISTS(SELECT 1 FROM public.expression_catalog e WHERE e.normalized_key=key AND e.lexeme_id=x.id) DESC,x.created_at,x.id LIMIT 1;
  IF FOUND THEN NEW.lemma:=l.lemma;
  ELSIF (private.d10_identity_variant_info_v2(NEW.lemma)->>'complete')::boolean THEN
   SELECT x.* INTO l FROM private.d10_identity_keys_v2 k JOIN public.lexemes x ON x.id=k.lexeme_id
   WHERE k.kind='spelling' AND k.value=ANY(private.d10_expression_spellings_loose_v1(NEW.lemma)) AND x.pos='expression'
    AND (private.d10_identity_variant_info_v2(x.lemma)->>'complete')::boolean
    AND private.d10_expression_spellings_loose_v1(x.lemma) @> private.d10_expression_spellings_loose_v1(NEW.lemma)
    AND private.d10_expression_spellings_loose_v1(x.lemma) <@ private.d10_expression_spellings_loose_v1(NEW.lemma)
    AND private.d10_catalog_registered_anchor_v2(x.id)
   ORDER BY private.d10_card_evidence_score_v1(x.id) DESC,x.created_at,x.id LIMIT 1;
   IF FOUND THEN NEW.lemma:=l.lemma; END IF;
  END IF;
 END IF;
 RETURN NEW;
END $function$
