-- live definition (pg_get_functiondef), overloads: 1

-- args: p_id uuid
CREATE OR REPLACE FUNCTION private.d10_identity_reindex_v2(p_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE l public.lexemes%rowtype; info jsonb; k text;
BEGIN
 DELETE FROM private.d10_identity_keys_v2 WHERE lexeme_id=p_id;
 SELECT * INTO l FROM public.lexemes WHERE id=p_id;
 IF NOT FOUND OR coalesce(l.dictionary_status,'active')='excluded' OR coalesce(l.homograph_key,'')<>'' THEN RETURN; END IF;
 INSERT INTO private.d10_identity_keys_v2 VALUES('lemma',lower(btrim(l.lemma)),l.id) ON CONFLICT DO NOTHING;
 IF l.pos='expression' THEN
  k:=public.d10_expression_lemma_identity_v1(l.lemma);
  INSERT INTO private.d10_identity_keys_v2 VALUES('expr',k,l.id) ON CONFLICT DO NOTHING;
  IF k LIKE '% %' THEN INSERT INTO private.d10_identity_keys_v2 VALUES('tail',substr(k,length(split_part(k,' ',1))+1),l.id) ON CONFLICT DO NOTHING;END IF;
  info:=private.d10_identity_variant_info_v2(l.lemma);
  IF (info->>'complete')::boolean THEN
   INSERT INTO private.d10_identity_keys_v2 SELECT 'spelling',x,l.id FROM jsonb_array_elements_text(info->'spellings') x ON CONFLICT DO NOTHING;
  END IF;
 ELSE
  INSERT INTO private.d10_identity_keys_v2 SELECT 'form',x,l.id FROM unnest(private.d10_identity_forms_v2(l.id)) x ON CONFLICT DO NOTHING;
 END IF;
END $function$
