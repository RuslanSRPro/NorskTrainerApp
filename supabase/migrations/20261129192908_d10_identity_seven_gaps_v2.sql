-- C-1129-01..07: identity evidence, variant parity, content candidates and bounded discovery.
-- No existing card is hidden/restored by this migration. Data changes happen through the existing job lifecycle.
BEGIN;
DO $guard$ BEGIN
IF md5(replace(pg_get_functiondef('private.d10_card_identity_proof_v1(uuid, uuid)'::regprocedure),chr(13),''))<>'1c000132f93ec2847028553a805d2e37' THEN RAISE EXCEPTION 'identity audit changed: d10_card_identity_proof_v1';END IF;
IF md5(replace(pg_get_functiondef('private.d10_duplicate_write_guard_v1()'::regprocedure),chr(13),''))<>'c52c37e59851081a068e62873c922ed1' THEN RAISE EXCEPTION 'identity audit changed: d10_duplicate_write_guard_v1';END IF;
IF md5(replace(pg_get_functiondef('public.d10_hide_identity_card_v1(uuid, uuid, uuid)'::regprocedure),chr(13),''))<>'9593510ce8710596798a70c54d30f67c' THEN RAISE EXCEPTION 'identity audit changed: d10_hide_identity_card_v1';END IF;
IF md5(replace(pg_get_functiondef('private.d10_card_evidence_score_v1(uuid)'::regprocedure),chr(13),''))<>'735a984c1761f867e3e823c8404dd1d0' THEN RAISE EXCEPTION 'identity audit changed: d10_card_evidence_score_v1';END IF;
IF md5(replace(pg_get_functiondef('private.d10_card_identity_candidates_v1(uuid[])'::regprocedure),chr(13),''))<>'b4b7c0e8e0a5a8c61e32164e3d419c2b' THEN RAISE EXCEPTION 'identity audit changed: d10_card_identity_candidates_v1';END IF;
END $guard$;
CREATE OR REPLACE FUNCTION private.d10_identity_variant_info_v2(p_text text)
RETURNS jsonb LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE SET search_path TO pg_catalog,public AS $f$
DECLARE todo text[]:=ARRAY[lower(regexp_replace(btrim(normalize(coalesce(p_text,''),NFC)),'^å[[:space:]]+','','i'))];
 done text[]:='{}'; s text; a text; o text; sl text; first_text text; at integer; i integer; best integer;
 before_text text; after_text text; part text; branches text[]; n integer:=0; complete boolean:=true;
BEGIN
 WHILE cardinality(todo)>0 AND cardinality(done)<24 LOOP
  s:=todo[1];todo:=todo[2:];a:=substring(s from '\[[^\[\]]*\]');o:=substring(s from '\([^()]*\)');
  sl:=CASE WHEN s~'\S\s+\S' THEN substring(s from '[[:alnum:]_]+(/[[:alnum:]_]+)+') END;
  first_text:=NULL;best:=2147483647;
  FOREACH part IN ARRAY ARRAY[o,a,sl] LOOP
   IF part IS NOT NULL AND position(part IN s)<best THEN first_text:=part;best:=position(part IN s); END IF;
  END LOOP;
  IF first_text IS NULL THEN
   s:=btrim(regexp_replace(s,'[[:space:]]+',' ','g'));
   IF s<>'' AND NOT s=ANY(done) THEN done:=array_append(done,s);END IF;
  ELSE
   before_text:=left(s,best-1);after_text:=substr(s,best+length(first_text));
   IF first_text=o THEN branches:=ARRAY[substr(o,2,length(o)-2),''];
   ELSIF first_text=a THEN branches:=string_to_array(substr(a,2,length(a)-2),'|');
   ELSE branches:=string_to_array(sl,'/');END IF;
   FOREACH part IN ARRAY branches LOOP todo:=array_append(todo,before_text||btrim(part)||after_text);END LOOP;
  END IF;
  IF cardinality(todo)>96 THEN todo:=todo[1:96];complete:=false;END IF;
 END LOOP;
 IF cardinality(todo)>0 THEN complete:=false;END IF;
 RETURN jsonb_build_object('spellings',to_jsonb(done),'complete',complete);
END $f$;
CREATE OR REPLACE FUNCTION private.d10_expression_spellings_v1(p_text text)
RETURNS text[] LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path TO pg_catalog,public AS $f$
 SELECT coalesce(array_agg(x),'{}') FROM jsonb_array_elements_text(private.d10_identity_variant_info_v2(p_text)->'spellings') x;
$f$;
CREATE OR REPLACE FUNCTION private.d10_expression_spellings_loose_v1(p_text text)
RETURNS text[] LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path TO pg_catalog,public,private AS $f$
 SELECT coalesce(array_agg(DISTINCT public.d10_expression_lemma_identity_v1(x)),'{}') FROM unnest(private.d10_expression_spellings_v1(p_text)) x;
$f$;

-- Keep the old BM-only helper unchanged: never mix a NAOB or Lexin ID into an article bigint.
CREATE OR REPLACE FUNCTION private.d10_identity_own_records_v2(p_id uuid)
RETURNS text[] LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO pg_catalog,public AS $f$
 SELECT coalesce(array_agg(DISTINCT k ORDER BY k),'{}') FROM (
  SELECT 'Ordbokene:'||x AS k FROM unnest(private.d10_card_own_articles_v1(p_id)) x
  UNION SELECT 'NAOB:'||lower(c.slug) FROM private.d10_naob_homograph_cards_v1 c
   WHERE c.card_lexeme_id=p_id AND c.decision IN ('main_article','r9_card')
  UNION SELECT 'Lexin:'||t.source_entry_id FROM public.entity_translations t JOIN public.lexemes l ON l.id=t.lexeme_id
   WHERE t.lexeme_id=p_id AND t.expression_id IS NULL AND t.source='lexin' AND t.source_entry_id IS NOT NULL AND t.source_pos=l.pos
 ) q;
$f$;
CREATE OR REPLACE FUNCTION private.d10_identity_has_own_record_v2(p_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO pg_catalog,public AS $f$
 SELECT cardinality(private.d10_identity_own_records_v2(p_id))>0 OR EXISTS(
  SELECT 1 FROM public.lexemes l CROSS JOIN LATERAL jsonb_each(coalesce(l.verification_evidence,'{}')) e
  WHERE l.id=p_id AND e.key IN ('Ordbokene','NAOB','Lexin','Wiktionary')
  AND coalesce(e.value->>'found','false')='true'
  AND (coalesce(e.value->>'registered_entry',e.value->'evidence'->>'registered_entry','false')='true'
   OR(coalesce(e.value->>'whole_unit_match',e.value->'evidence'->>'whole_unit_match','false')='true'
      AND e.value->'evidence'->>'original_quality' IN ('learner_dictionary','structured_entry_match')))
  AND coalesce(e.value->'evidence'->>'pos_match',e.value->>'pos_match')='match');
$f$;
CREATE OR REPLACE FUNCTION private.d10_identity_same_records_v2(a uuid,b uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO pg_catalog,public AS $f$
 WITH sets AS(SELECT private.d10_identity_own_records_v2(a) aa,private.d10_identity_own_records_v2(b) bb)
 SELECT CASE WHEN ARRAY(SELECT x FROM unnest(aa) x WHERE x LIKE 'Ordbokene:%') <> '{}' AND ARRAY(SELECT x FROM unnest(bb) x WHERE x LIKE 'Ordbokene:%') <> '{}' THEN ARRAY(SELECT x FROM unnest(aa) x WHERE x LIKE 'Ordbokene:%') = ARRAY(SELECT x FROM unnest(bb) x WHERE x LIKE 'Ordbokene:%') ELSE aa&&bb AND NOT EXISTS(
  SELECT 1 FROM unnest(ARRAY['Ordbokene:','NAOB:','Lexin:']) prefix
  WHERE EXISTS(SELECT 1 FROM unnest(aa) x WHERE x LIKE prefix||'%')
    AND EXISTS(SELECT 1 FROM unnest(bb) x WHERE x LIKE prefix||'%')
    AND ARRAY(SELECT x FROM unnest(aa) x WHERE x LIKE prefix||'%' ORDER BY x)
       IS DISTINCT FROM ARRAY(SELECT x FROM unnest(bb) x WHERE x LIKE prefix||'%' ORDER BY x)) END FROM sets;
$f$;
CREATE OR REPLACE FUNCTION private.d10_identity_forms_v2(p_id uuid)
RETURNS text[] LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO pg_catalog,public AS $f$
 SELECT coalesce(array_agg(DISTINCT lower(btrim(v))),'{}') FROM(
  SELECT unnest(d.primary_values||d.alternative_values) v FROM public.lexeme_form_display_v2 d WHERE d.lexeme_id=p_id AND d.dictionary_code='bm'
  UNION ALL SELECT unnest(n.primary_values||n.alternative_values) FROM public.lexeme_naob_forms_v1 n WHERE n.lexeme_id=p_id
 ) f;
$f$;
CREATE OR REPLACE FUNCTION private.d10_catalog_registered_anchor_v2(p_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO pg_catalog,public AS $f$
 SELECT EXISTS(SELECT 1 FROM public.expression_catalog e JOIN public.verification_stars_v1 s
   ON (s.entity_type='expression' AND s.entity_id=e.id OR s.entity_type='lexeme' AND s.entity_id=e.lexeme_id)
  CROSS JOIN LATERAL jsonb_each_text(coalesce(s.rating->'sources','{}')) q
  WHERE e.lexeme_id=p_id AND q.key IN ('ordbokene','naob','lexin','wiktionary')
   AND q.value IN ('article','record','entry','learner_entry'));
$f$;

-- Reverse lookup keys, not copied dictionary facts or translations. Populated once; row changes refresh only their card.
CREATE TABLE IF NOT EXISTS private.d10_identity_keys_v2(
 kind text NOT NULL,value text NOT NULL,lexeme_id uuid NOT NULL REFERENCES public.lexemes(id) ON DELETE CASCADE,
 PRIMARY KEY(kind,value,lexeme_id));
CREATE INDEX IF NOT EXISTS d10_identity_keys_v2_card ON private.d10_identity_keys_v2(lexeme_id);
ALTER TABLE private.d10_identity_keys_v2 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.d10_identity_keys_v2 FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE FUNCTION private.d10_identity_reindex_v2(p_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog,public AS $f$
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
END $f$;
CREATE OR REPLACE FUNCTION private.d10_identity_index_trg_v2()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog,public AS $f$
DECLARE ids uuid[]; id uuid;
BEGIN
 IF TG_TABLE_NAME='lexemes' THEN ids:=ARRAY[CASE WHEN TG_OP='DELETE' THEN OLD.id ELSE NEW.id END];
 ELSE ids:=ARRAY[CASE WHEN TG_OP<>'INSERT' THEN OLD.lexeme_id END,CASE WHEN TG_OP<>'DELETE' THEN NEW.lexeme_id END];END IF;
 FOR id IN SELECT DISTINCT x FROM unnest(ids) x WHERE x IS NOT NULL LOOP PERFORM private.d10_identity_reindex_v2(id);END LOOP;
 RETURN NULL;
END $f$;
CREATE TRIGGER d10_identity_index_card_v2 AFTER INSERT OR DELETE OR UPDATE OF lemma,pos,homograph_key,dictionary_status ON public.lexemes FOR EACH ROW EXECUTE FUNCTION private.d10_identity_index_trg_v2();
CREATE TRIGGER d10_identity_index_bm_forms_v2 AFTER INSERT OR UPDATE OR DELETE ON public.lexeme_form_display_v2 FOR EACH ROW EXECUTE FUNCTION private.d10_identity_index_trg_v2();
CREATE TRIGGER d10_identity_index_naob_forms_v2 AFTER INSERT OR UPDATE OR DELETE ON public.lexeme_naob_forms_v1 FOR EACH ROW EXECUTE FUNCTION private.d10_identity_index_trg_v2();
-- Set-based initial fill: no one-function-call-per-card pass over the database.
INSERT INTO private.d10_identity_keys_v2
 SELECT 'lemma',lower(btrim(l.lemma)),l.id FROM public.lexemes l WHERE coalesce(l.dictionary_status,'active')<>'excluded' AND coalesce(l.homograph_key,'')='' ON CONFLICT DO NOTHING;
INSERT INTO private.d10_identity_keys_v2
 SELECT 'expr',public.d10_expression_lemma_identity_v1(l.lemma),l.id FROM public.lexemes l WHERE l.pos='expression' AND coalesce(l.dictionary_status,'active')<>'excluded' AND coalesce(l.homograph_key,'')='' ON CONFLICT DO NOTHING;
INSERT INTO private.d10_identity_keys_v2
 SELECT 'tail',substr(k,length(split_part(k,' ',1))+1),l.id FROM public.lexemes l CROSS JOIN LATERAL(SELECT public.d10_expression_lemma_identity_v1(l.lemma) k) q
 WHERE l.pos='expression' AND k LIKE '% %' AND coalesce(l.dictionary_status,'active')<>'excluded' AND coalesce(l.homograph_key,'')='' ON CONFLICT DO NOTHING;
INSERT INTO private.d10_identity_keys_v2
 SELECT 'spelling',x,l.id FROM public.lexemes l CROSS JOIN LATERAL(SELECT private.d10_identity_variant_info_v2(l.lemma) j) q CROSS JOIN LATERAL jsonb_array_elements_text(j->'spellings') x
 WHERE l.pos='expression' AND (j->>'complete')::boolean AND coalesce(l.dictionary_status,'active')<>'excluded' AND coalesce(l.homograph_key,'')='' ON CONFLICT DO NOTHING;
INSERT INTO private.d10_identity_keys_v2
 SELECT 'form',lower(btrim(v)),d.lexeme_id FROM public.lexeme_form_display_v2 d JOIN public.lexemes l ON l.id=d.lexeme_id CROSS JOIN LATERAL unnest(d.primary_values||d.alternative_values) v
 WHERE d.dictionary_code='bm' AND l.pos<>'expression' AND coalesce(l.dictionary_status,'active')<>'excluded' AND coalesce(l.homograph_key,'')='' ON CONFLICT DO NOTHING;
INSERT INTO private.d10_identity_keys_v2
 SELECT 'form',lower(btrim(v)),d.lexeme_id FROM public.lexeme_naob_forms_v1 d JOIN public.lexemes l ON l.id=d.lexeme_id CROSS JOIN LATERAL unnest(d.primary_values||d.alternative_values) v
 WHERE l.pos<>'expression' AND coalesce(l.dictionary_status,'active')<>'excluded' AND coalesce(l.homograph_key,'')='' ON CONFLICT DO NOTHING;

CREATE OR REPLACE FUNCTION private.d10_card_identity_proof_v1(p_alias uuid, p_main uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE a public.lexemes%rowtype; m public.lexemes%rowtype; aa bigint[]; ma bigint[]; last_action text;
  ka text; km text; fa text; fm text;
BEGIN
  SELECT * INTO a FROM public.lexemes WHERE id = p_alias;
  SELECT * INTO m FROM public.lexemes WHERE id = p_main;
  IF a.id IS NULL OR m.id IS NULL OR a.id = m.id THEN RETURN jsonb_build_object('ok', false, 'reason', 'missing_or_same'); END IF;
  IF coalesce(a.homograph_key, '') <> '' OR coalesce(m.homograph_key, '') <> '' THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'homograph_card_r8_r9');
  END IF;
  IF coalesce(m.dictionary_status, 'active') = 'excluded' THEN RETURN jsonb_build_object('ok', false, 'reason', 'main_hidden'); END IF;
  -- R1
  IF a.pos = 'expression' AND m.pos = 'expression' THEN
    IF private.d10_expression_identity_loose_v1(a.lemma) <> private.d10_expression_identity_loose_v1(m.lemma) THEN
      -- R1f: the same expression with the verb in another form ("bryr seg om" = "bry seg om"): the first word of the
      -- hidden one is a form of a verb card with its own article whose lemma is the first word of the main one, the
      -- rest is identical; never when that first word is a verb of its own ("sette på" is not "se på"); never when the
      -- hidden one has its own catalog entry ("vær så god" stays next to "være så god")
      ka := private.d10_expression_identity_loose_v1(a.lemma); km := private.d10_expression_identity_loose_v1(m.lemma);
      fa := split_part(ka, ' ', 1); fm := split_part(km, ' ', 1);
      IF ka LIKE '% %' AND km LIKE '% %' AND substr(ka, length(fa) + 1) = substr(km, length(fm) + 1) AND fa <> fm
         AND EXISTS (SELECT 1 FROM public.lexemes v WHERE lower(btrim(v.lemma)) = fm AND v.pos = 'verb'
                       AND coalesce(v.dictionary_status, 'active') <> 'excluded'
                       AND private.d10_identity_has_own_record_v2(v.id)
                       AND fa = ANY (private.d10_identity_forms_v2(v.id)))
         AND NOT EXISTS (SELECT 1 FROM public.lexemes w WHERE lower(btrim(w.lemma)) = fa AND w.pos = 'verb'
                       AND coalesce(w.dictionary_status, 'active') <> 'excluded'
                       AND private.d10_identity_has_own_record_v2(w.id))
         AND NOT private.d10_catalog_dictionary_entry_v1(a.id) /* C-1123-46 */
         AND private.d10_catalog_registered_anchor_v2(m.id) THEN
        RETURN jsonb_build_object('ok', true, 'rule', 'R1', 'proof', 'verb_form_in_expression', 'form', fa, 'lemma', fm);
      END IF;
      -- R1o (C-1123-32): the same entry with its alternatives in another order ("[rett|rank] som et lys" =
      -- "[rank|rett] som et lys"): exactly the same set of spellings. Both may have a catalog entry (the same entry
      -- written twice); the better card by evidence stays (orientation of the candidates).
      IF cardinality(private.d10_expression_spellings_loose_v1(a.lemma))>1 AND cardinality(private.d10_expression_spellings_loose_v1(m.lemma))>1
         AND (private.d10_identity_variant_info_v2(a.lemma)->>'complete')::boolean AND (private.d10_identity_variant_info_v2(m.lemma)->>'complete')::boolean
         AND (SELECT array_agg(x ORDER BY x) FROM unnest(private.d10_expression_spellings_loose_v1(a.lemma)) x)
           = (SELECT array_agg(x ORDER BY x) FROM unnest(private.d10_expression_spellings_loose_v1(m.lemma)) x) THEN
        RETURN jsonb_build_object('ok', true, 'rule', 'R1', 'proof', 'same_spellings_other_order');
      END IF;
      -- R1v (C-1123-31): the hidden one is one spelling of the main one's dictionary entry with alternatives
      -- ("bli skilt" of "[være|bli] skilt"); never when the hidden one has its own catalog entry (then it is an
      -- entry of its own in the dictionary and stays)
      IF (private.d10_identity_variant_info_v2(m.lemma)->>'complete')::boolean AND cardinality(private.d10_expression_spellings_loose_v1(m.lemma))>1 AND ka = ANY (private.d10_expression_spellings_loose_v1(m.lemma))
         AND NOT private.d10_catalog_dictionary_entry_v1(a.id) /* C-1123-46 */
         AND private.d10_catalog_registered_anchor_v2(m.id) THEN
        RETURN jsonb_build_object('ok', true, 'rule', 'R1', 'proof', 'spelling_of_entry_with_alternatives');
      END IF;
      RETURN jsonb_build_object('ok', false, 'reason', 'expression_identity_differs');
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.expression_catalog e WHERE e.lexeme_id IN (a.id, m.id)) THEN
      RETURN jsonb_build_object('ok', false, 'reason', 'no_catalog_binding');
    END IF;
    RETURN jsonb_build_object('ok', true, 'rule', 'R1',
      'proof', CASE WHEN public.d10_expression_lemma_identity_v1(a.lemma) = public.d10_expression_lemma_identity_v1(m.lemma)
                    THEN 'same_expression_identity' ELSE 'optional_parentheses' END);
  END IF;
  IF a.pos = 'expression' OR m.pos = 'expression' THEN RETURN jsonb_build_object('ok', false, 'reason', 'word_vs_expression'); END IF;
  aa := private.d10_card_own_articles_v1(a.id);
  ma := private.d10_card_own_articles_v1(m.id);
  IF a.pos = m.pos THEN
    -- R2
    IF private.d10_identity_same_records_v2(a.id,m.id) THEN
      IF lower(btrim(a.lemma)) = ANY (private.d10_identity_forms_v2(m.id)) OR lower(btrim(m.lemma)) = ANY (private.d10_identity_forms_v2(a.id)) THEN
        RETURN jsonb_build_object('ok', true, 'rule', 'R2', 'proof', 'same_own_article', 'articles', (SELECT to_jsonb(array_agg(x ORDER BY x)) FROM unnest(aa) x WHERE x = ANY (ma)));
      END IF;
      RETURN jsonb_build_object('ok', false, 'reason', 'same_article_not_a_variant');
    END IF;
    IF private.d10_identity_has_own_record_v2(a.id) THEN RETURN jsonb_build_object('ok', false, 'reason', 'alias_has_own_article'); END IF;
    -- R3
    IF private.d10_identity_has_own_record_v2(m.id) AND lower(btrim(a.lemma)) <> lower(btrim(m.lemma))
       AND lower(btrim(a.lemma)) = ANY (private.d10_identity_forms_v2(m.id)) THEN
      IF coalesce(a.verification_evidence -> 'Ordbokene' ->> 'registered_entry',
                  a.verification_evidence -> 'Ordbokene' -> 'evidence' ->> 'registered_entry') = 'true' THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'alias_registered_in_ordbokene');
      END IF;
      RETURN jsonb_build_object('ok', true, 'rule', 'R3', 'proof', 'inflected_form_without_own_article',
        'checked', a.verification_evidence -> 'Ordbokene' IS NOT NULL);
    END IF;
    RETURN jsonb_build_object('ok', false, 'reason', 'no_rule');
  END IF;
  -- R4 (different part of speech, same lemma)
  IF lower(btrim(a.lemma)) <> lower(btrim(m.lemma)) THEN RETURN jsonb_build_object('ok', false, 'reason', 'different_lemma'); END IF;
  IF private.d10_identity_has_own_record_v2(a.id) THEN RETURN jsonb_build_object('ok', false, 'reason', 'alias_has_own_article'); END IF;
  IF NOT private.d10_identity_has_own_record_v2(m.id) THEN RETURN jsonb_build_object('ok', false, 'reason', 'main_without_own_article'); END IF;
  SELECT i.result_summary ->> 'card_action' INTO last_action FROM public.lexeme_processing_items i
  WHERE i.lexeme_id = a.id ORDER BY i.created_at DESC, i.id DESC LIMIT 1;
  IF last_action IS DISTINCT FROM 'pos_not_confirmed' THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'pos_not_marked_unconfirmed', 'last_action', last_action);
  END IF;
  RETURN jsonb_build_object('ok', true, 'rule', 'R4', 'proof', 'pos_not_confirmed_other_pos_has_own_article',
    'main_pos', m.pos, 'main_articles', to_jsonb(ma));
END $function$;

CREATE OR REPLACE FUNCTION private.d10_card_evidence_score_v1(p_id uuid)
RETURNS integer LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO pg_catalog,public AS $f$
 SELECT (CASE WHEN private.d10_catalog_registered_anchor_v2(p_id) THEN 50000
              WHEN private.d10_identity_has_own_record_v2(p_id) THEN 40000 ELSE 0 END)
 + coalesce((SELECT stars*100 FROM public.verification_stars_v1 WHERE entity_type='lexeme' AND entity_id=p_id),0)
 + coalesce((SELECT sum(points)::integer FROM(SELECT max(CASE WHEN t.language_code='uk' THEN 30 ELSE 15 END) points
   FROM public.entity_translations t WHERE t.lexeme_id=p_id AND t.language_code IN ('uk','en')
    AND t.translation_type IN ('primary','expression_primary') AND nullif(btrim(t.translation),'') IS NOT NULL
    AND (t.source IN ('manual','lexin') OR t.enrichment_evidence->'review'->>'status'='accepted') GROUP BY t.language_code) q),0)
 + CASE WHEN EXISTS(SELECT 1 FROM public.entity_examples e WHERE e.lexeme_id=p_id AND e.language_code='nb'
   AND nullif(btrim(e.example_text),'') IS NOT NULL AND nullif(btrim(e.translation_uk),'') IS NOT NULL
   AND(e.source IN ('manual','lexin') OR e.enrichment_evidence->'review'->>'status'='accepted')) THEN 10 ELSE 0 END;
$f$;
CREATE OR REPLACE FUNCTION private.d10_card_identity_candidates_v1(p_ids uuid[])
RETURNS TABLE(alias_id uuid,main_id uuid) LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO pg_catalog,public AS $f$
 WITH me AS MATERIALIZED(SELECT k.* FROM private.d10_identity_keys_v2 k WHERE k.lexeme_id=ANY(p_ids)),
 pairs AS(
 SELECT x.lexeme_id a,y.lexeme_id b FROM me x JOIN private.d10_identity_keys_v2 y ON y.kind=x.kind AND y.value=x.value AND y.lexeme_id<>x.lexeme_id
  WHERE x.kind IN ('lemma','expr','spelling','tail')
 UNION SELECT x.lexeme_id,y.lexeme_id FROM me x JOIN private.d10_identity_keys_v2 y ON x.kind='lemma' AND y.kind='form' AND x.value=y.value AND x.lexeme_id<>y.lexeme_id
 UNION SELECT x.lexeme_id,y.lexeme_id FROM me x JOIN private.d10_identity_keys_v2 y ON x.kind='form' AND y.kind='lemma' AND x.value=y.value AND x.lexeme_id<>y.lexeme_id),
 uniq AS(SELECT DISTINCT least(a::text,b::text)::uuid a,greatest(a::text,b::text)::uuid b FROM pairs)
 SELECT CASE WHEN private.d10_card_better_main_v1(a,b) THEN b ELSE a END,
        CASE WHEN private.d10_card_better_main_v1(a,b) THEN a ELSE b END FROM uniq;
$f$;

-- A hidden card's content is retained and inventoried, not silently trusted or discarded.
CREATE OR REPLACE FUNCTION private.d10_duplicate_content_inventory_v2(p_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO pg_catalog,public AS $f$
 SELECT jsonb_build_object('status','requires_current_basis_review','lexeme_id',p_id,
 'translations',coalesce((SELECT jsonb_agg(to_jsonb(t)) FROM public.entity_translations t
   WHERE t.lexeme_id=p_id OR t.expression_id IN(SELECT id FROM public.expression_catalog WHERE lexeme_id=p_id)),'[]'),
 'examples',coalesce((SELECT jsonb_agg(to_jsonb(e)) FROM public.entity_examples e
   WHERE e.lexeme_id=p_id OR e.expression_id IN(SELECT id FROM public.expression_catalog WHERE lexeme_id=p_id)),'[]'),
 'definitions',coalesce((SELECT jsonb_agg(to_jsonb(d)) FROM public.entity_definitions d
   WHERE d.lexeme_id=p_id OR d.expression_id IN(SELECT id FROM public.expression_catalog WHERE lexeme_id=p_id)),'[]'));
$f$;
CREATE OR REPLACE FUNCTION public.d10_duplicate_content_candidates_v2(p_entity_id uuid,p_kind text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO pg_catalog,public AS $f$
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
END $f$;
REVOKE ALL ON FUNCTION public.d10_duplicate_content_candidates_v2(uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.d10_duplicate_content_candidates_v2(uuid,text) TO service_role;

CREATE OR REPLACE FUNCTION public.d10_hide_identity_card_v1(p_alias uuid, p_main uuid, p_job_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE v_main uuid; a public.lexemes%rowtype; proof jsonb; r record;
BEGIN
  PERFORM pg_advisory_xact_lock(20261123, 1);   -- same lock as d10_hide_confirmed_duplicate_v1
  v_main := private.d10_canonical_card_id_v1(p_main);
  IF private.d10_canonical_card_id_v1(p_alias) <> p_alias THEN
    RETURN jsonb_build_object('ok', true, 'action', 'already_hidden');
  END IF;
  PERFORM 1 FROM public.lexemes WHERE id IN (p_alias, v_main) ORDER BY id FOR UPDATE;
  proof := private.d10_card_identity_proof_v1(p_alias, v_main);
  IF NOT coalesce((proof ->> 'ok')::boolean, false) THEN
    RETURN jsonb_build_object('ok', false, 'action', 'kept', 'reason', proof ->> 'reason');
  END IF;
  SELECT * INTO a FROM public.lexemes WHERE id = p_alias;
  INSERT INTO private.d10_duplicate_policy_backup_v1(key,payload)
  VALUES('identity7:content:'||p_alias||':'||coalesce(p_job_id::text,'manual'),private.d10_duplicate_content_inventory_v2(p_alias))
  ON CONFLICT(key) DO NOTHING;
  proof:=proof||jsonb_build_object('content_review','requires_current_basis_review','identity_version','C-1129-v2');

  INSERT INTO private.d10_duplicate_policy_backup_v1(key, payload)
  SELECT 'identity:lexeme:' || l.id, to_jsonb(l) FROM public.lexemes l WHERE l.id IN (p_alias, v_main)
  ON CONFLICT (key) DO NOTHING;
  INSERT INTO private.d10_duplicate_policy_backup_v1(key, payload)
  SELECT 'identity:progress:' || p.id, to_jsonb(p) FROM public.learning_progress p WHERE p.lexeme_id IN (p_alias, v_main)
  ON CONFLICT (key) DO NOTHING;
  INSERT INTO private.d10_duplicate_policy_backup_v1(key, payload)
  SELECT 'identity:review:' || x.id, to_jsonb(x) FROM public.reviews x WHERE x.lexeme_id = p_alias
  ON CONFLICT (key) DO NOTHING;
  -- progress of the same user on both cards: the row with more repetitions stays on the main card
  FOR r IN SELECT pa.id aid, pm.id mid, coalesce(pa.repetitions, 0) ar, coalesce(pm.repetitions, 0) mr
           FROM public.learning_progress pa JOIN public.learning_progress pm ON pm.user_id = pa.user_id
           WHERE pa.lexeme_id = p_alias AND pm.lexeme_id = v_main LOOP
    IF r.ar > r.mr THEN
      DELETE FROM public.learning_progress WHERE id = r.mid;
    ELSE
      DELETE FROM public.learning_progress WHERE id = r.aid;
    END IF;
  END LOOP;
  UPDATE public.learning_progress SET lexeme_id = v_main WHERE lexeme_id = p_alias;
  UPDATE public.reviews SET lexeme_id = v_main WHERE lexeme_id = p_alias;
  INSERT INTO private.d10_lexeme_merge_links_v1(hidden_lexeme_id, visible_lexeme_id, reason, job_id, state,
    previous_dictionary_status, previous_exclusion_reason, evidence)
  VALUES (p_alias, v_main, 'confirmed_unit_duplicate', p_job_id, 'hidden', a.dictionary_status, a.dictionary_exclusion_reason,
    proof || jsonb_build_object('mechanism', 'd10_card_identity_v1', 'previous_is_learning_lexeme', a.is_learning_lexeme,
      'automatic_delete', false));
  UPDATE private.d10_lexeme_merge_links_v1 SET visible_lexeme_id = v_main
  WHERE visible_lexeme_id = p_alias AND state = 'hidden' AND reason = 'confirmed_unit_duplicate';
  UPDATE public.lexemes SET dictionary_status = 'excluded', is_learning_lexeme = false,
    dictionary_exclusion_reason = 'd10_duplicate_of:' || v_main, updated_at = now()
  WHERE id = p_alias;
  RETURN jsonb_build_object('ok', true, 'action', 'hidden', 'hidden_id', p_alias, 'main_id', v_main,
    'rule', proof ->> 'rule', 'proof', proof ->> 'proof');
END $function$;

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
END $function$;

-- Run bounded pages before enrichment, not only when the job ends. Existing proof/hide/restore stays the owner.
CREATE OR REPLACE FUNCTION public.d10_prepare_job_identity_v2(p_job_id uuid,p_limit integer DEFAULT 200)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog,public AS $f$
DECLARE ids uuid[]; actions jsonb; old public.lexeme_processing_items%rowtype; target public.lexemes%rowtype;
 target_expression uuid; replacement uuid; added integer:=0; redirected integer:=0; remaining boolean;
BEGIN
 PERFORM pg_advisory_xact_lock(hashtextextended('identity-prepare:'||p_job_id,0));
 SELECT coalesce(array_agg(DISTINCT x.id) FILTER(WHERE x.id IS NOT NULL),'{}') INTO ids FROM(
 SELECT coalesce(i.lexeme_id,e.lexeme_id) id FROM public.lexeme_processing_items i
 LEFT JOIN public.expression_catalog e ON e.id=i.expression_id
 WHERE i.job_id=p_job_id AND i.current_stage='semantic_audit'
  AND coalesce(i.result_summary->>'identity_version','')<>'C-1129-v2'
 ORDER BY i.id LIMIT least(greatest(p_limit,1),200)) x;
 SELECT coalesce(jsonb_agg(to_jsonb(a)),'[]') INTO actions FROM public.d10_card_identity_sweep_v1(ids,p_job_id,false) a;
 FOR old IN SELECT i.* FROM public.lexeme_processing_items i LEFT JOIN public.expression_catalog e ON e.id=i.expression_id
  WHERE i.job_id=p_job_id AND i.current_stage='semantic_audit' AND coalesce(i.lexeme_id,e.lexeme_id)=ANY(ids)
    AND coalesce(i.result_summary->>'identity_version','')<>'C-1129-v2' ORDER BY i.id LOOP
  SELECT l.* INTO target FROM public.lexemes l WHERE l.id=private.d10_canonical_card_id_v1(coalesce(old.lexeme_id,(SELECT lexeme_id FROM public.expression_catalog WHERE id=old.expression_id)));
  IF target.id IS NOT NULL AND target.id IS DISTINCT FROM coalesce(old.lexeme_id,(SELECT lexeme_id FROM public.expression_catalog WHERE id=old.expression_id)) THEN
   target_expression:=NULL;
   IF target.pos='expression' THEN
    SELECT e.id INTO target_expression FROM public.expression_catalog e WHERE e.lexeme_id=target.id
    ORDER BY (e.normalized_key=public.d10_expression_lemma_identity_v1(target.lemma)) DESC,e.created_at,e.id LIMIT 1;
    IF target_expression IS NULL THEN RAISE EXCEPTION 'identity main expression has no catalog';END IF;
   END IF;
   SELECT i.id INTO replacement FROM public.lexeme_processing_items i
    WHERE i.job_id=p_job_id AND i.id<>old.id AND (i.lexeme_id=target.id OR target_expression IS NOT NULL AND i.expression_id=target_expression)
    ORDER BY i.created_at,i.id LIMIT 1;
   IF replacement IS NULL THEN
    -- Recheck the same input slot, never append candidates to the fixed stage-2 composition.
    INSERT INTO private.d10_duplicate_policy_backup_v1(key,payload)
     VALUES('identity7:item:'||old.id,jsonb_build_object('item',to_jsonb(old),'checks',
       (SELECT jsonb_agg(to_jsonb(c)) FROM public.lexeme_source_checks c WHERE c.item_id=old.id))) ON CONFLICT(key) DO NOTHING;
    UPDATE public.lexeme_processing_items SET lexeme_id=target.id,expression_id=target_expression,
      normalized_input=target.lemma,normalized_lemma=target.lemma,pos=target.pos,status='pending',current_stage='source_checks',
      attempt_count=0,next_retry_at=NULL,last_error=NULL,started_at=NULL,finished_at=NULL,
      result_summary=(old.result_summary-ARRAY['resolved_features','expression_id','verification_evidence','verification_result','card_action'])||
       jsonb_build_object('identity_previous_lexeme_id',old.lexeme_id,'identity_version','C-1129-v2',
         'resolved_lexeme_id',target.id,'resolved_lemma',target.lemma,'promotion_status','identity_recheck_required'),updated_at=clock_timestamp()
      WHERE id=old.id;
    UPDATE public.lexeme_source_checks SET lexeme_id=target.id,query=target.lemma,
       query_type=CASE WHEN target.pos='expression' THEN 'expression' ELSE 'token' END,status='pending',quality=NULL,found=NULL,
       registered_entry=false,whole_unit_match=false,component_match=false,usage_match=false,
       attempt_count=0,next_retry_at=NULL,last_checked_at=NULL,error_code=NULL,error_message=NULL,
       previous_status=NULL,previous_quality=NULL,previous_found=NULL,verification_run_id=NULL,
       evidence='{}',urls='[]',authoritative_relations='[]',updated_at=clock_timestamp() WHERE item_id=old.id;
    IF NOT FOUND THEN RAISE EXCEPTION 'identity recheck has no source checks';END IF;
    added:=added+1;
   ELSE
    -- The existing canonical input owns processing; the excluded alias stays traceable.
    UPDATE public.lexeme_processing_items SET result_summary=result_summary||jsonb_build_object('identity_redirect_item',replacement) WHERE id=old.id;
   END IF;
   redirected:=redirected+1;
  END IF;
  UPDATE public.lexeme_processing_items SET result_summary=coalesce(result_summary,'{}')||jsonb_build_object('identity_version','C-1129-v2'),updated_at=clock_timestamp() WHERE id=old.id;
 END LOOP;
 SELECT EXISTS(SELECT 1 FROM public.lexeme_processing_items i LEFT JOIN public.expression_catalog e ON e.id=i.expression_id
  WHERE i.job_id=p_job_id AND i.current_stage='semantic_audit' AND coalesce(i.lexeme_id,e.lexeme_id) IS NOT NULL
   AND coalesce(i.result_summary->>'identity_version','')<>'C-1129-v2') INTO remaining;
 RETURN jsonb_build_object('ok',true,'cards',cardinality(ids),'actions',actions,'recheck_items_added',added,'redirected',redirected,'has_more',remaining);
END $f$;
REVOKE ALL ON FUNCTION public.d10_prepare_job_identity_v2(uuid,integer) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.d10_prepare_job_identity_v2(uuid,integer) TO service_role;
-- Private helpers are only reached through existing server functions, never directly from the app.
REVOKE ALL ON FUNCTION private.d10_identity_variant_info_v2(text),private.d10_identity_own_records_v2(uuid),private.d10_identity_has_own_record_v2(uuid),private.d10_identity_same_records_v2(uuid,uuid),private.d10_identity_forms_v2(uuid),private.d10_catalog_registered_anchor_v2(uuid),private.d10_identity_reindex_v2(uuid),private.d10_identity_index_trg_v2(),private.d10_duplicate_content_inventory_v2(uuid) FROM PUBLIC,anon,authenticated;
COMMIT;
