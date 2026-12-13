-- C-1212-07 / M301. No rewrite of existing cards.
-- Check exact M300 dependencies and wrapper bodies. Preserve signatures and privileges.
DO $m301$
DECLARE fn regprocedure; ddl text; h text; a text; b text;
BEGIN
 PERFORM set_config('lock_timeout','1500ms',true);
 IF (SELECT md5(replace(prosrc,chr(13),'')) FROM pg_proc WHERE oid='public.d10_publish_word_translations_v1(uuid,jsonb)'::regprocedure)
    IS DISTINCT FROM '363a8c9b919c95809eea58bd7f95722c' THEN RAISE EXCEPTION 'M301 requires the expected M300 publishers'; END IF;
 IF (SELECT md5(replace(prosrc,chr(13),'')) FROM pg_proc WHERE oid='public.d10_publish_expression_enrichment_v5(uuid,jsonb,jsonb)'::regprocedure)
    IS DISTINCT FROM '5285787ecde26d194cfca340c1e25c63' THEN RAISE EXCEPTION 'M301 requires the expected M300 publishers'; END IF;

CREATE OR REPLACE FUNCTION private.d10_m301_pair(ex boolean, lang text, txt text, ref text, ev jsonb,
  peer text, src text, entry text, val text, actual_ref text)
RETURNS boolean LANGUAGE plpgsql SET search_path TO pg_catalog IMMUTABLE AS $pair$
DECLARE
 r jsonb:=ev->'review'; ap jsonb:=r->'approved_proposal'; ctx jsonb:=ap->'context';
 ans jsonb:=ap->'answer'; retained jsonb:=ctx->'retained_language_basis';
 fieldname text:=CASE lang WHEN 'uk' THEN 'translation_ua' ELSE 'translation_en' END;
 peerfield text:=CASE lang WHEN 'uk' THEN 'translation_en' ELSE 'translation_ua' END;
 kept text:=CASE lang WHEN 'uk' THEN 'kept_english_translation' ELSE 'kept_ukrainian_translation' END;
BEGIN
 IF actual_ref IS NOT NULL AND actual_ref IS DISTINCT FROM ref THEN RETURN false; END IF;
 IF ctx IS NULL THEN RETURN false; END IF;
 IF src IS DISTINCT FROM 'lexin' OR nullif(btrim(entry),'') IS NULL OR nullif(btrim(val),'') IS NULL
 OR peer IS DISTINCT FROM (CASE lang WHEN 'uk' THEN 'en' ELSE 'uk' END)
 OR retained->>'language' IS DISTINCT FROM peer OR retained->>'source' IS DISTINCT FROM src
 OR retained->>'entry_id' IS DISTINCT FROM entry OR retained->>'sense_ref' IS DISTINCT FROM actual_ref
 OR ctx->>kept IS DISTINCT FROM val OR r->>'status' IS DISTINCT FROM 'accepted'
 OR (ap->'missing' IS DISTINCT FROM jsonb_build_array(fieldname) AND ap->'missing' IS DISTINCT FROM jsonb_build_array(fieldname,'example') AND ap->'missing' IS DISTINCT FROM jsonb_build_array('example',fieldname))
 OR ans->fieldname IS DISTINCT FROM jsonb_build_array(txt)
 OR ans->peerfield IS DISTINCT FROM jsonb_build_array(val)
 OR ans->'sense_refs' IS DISTINCT FROM jsonb_build_array(ref)
 OR ans->'kept_translation' IS DISTINCT FROM 'true'::jsonb THEN RETURN false; END IF;
 IF ex THEN
  RETURN (r->'checks' @> '{"same_selected_sense":true,"translation_quality":{"pair":true,"uk":true,"en":true}}'
    AND jsonb_array_length(r#>'{checks,translation_pairs}')=1
    AND (r#>'{checks,translation_pairs,0}') @> jsonb_build_object('index',0,'sense_ref',ref,
       'same_sense',true,'uk_supported',true,'en_supported',true,'uk_well_formed',true)) IS TRUE;
 END IF;
 RETURN (r @> '{"language_pair_supported":true,"translation_quality":{"pair":true,"uk":true,"en":true}}') IS TRUE;
END $pair$;
CREATE OR REPLACE FUNCTION private.d10_m301_prepare(k uuid, ex boolean, p jsonb, x jsonb) RETURNS void LANGUAGE plpgsql SET search_path TO pg_catalog AS $write$
DECLARE
 lang text := p#>>'{0,language_code}';
 ev jsonb := p#>'{0,enrichment_evidence}';
 ref text := nullif(ev->>'sense_ref','');
 txt text := p#>>'{0,translation}';
 a public.entity_translations%ROWTYPE;
 b public.entity_translations%ROWTYPE;
 z public.entity_translations%ROWTYPE;
 n int := 0;
BEGIN
 -- M300 retains accepted rank 2. Reject collisions without guessing which meaning to remove.
 IF ev#>>'{main_sense,g7}' IS DISTINCT FROM 'review:second_as_main' THEN
   IF coalesce(p#>>'{0,translation_rank}','1')='1' AND EXISTS (
     SELECT 1 FROM public.entity_translations t
     WHERE ((ex AND t.expression_id=k) OR (NOT ex AND t.lexeme_id=k AND t.expression_id IS NULL))
       AND t.language_code=lang AND t.source='ai_fallback' AND t.translation_rank=2
       AND t.translation_type IN ('primary','expression_primary')
       AND t.enrichment_evidence#>>'{review,status}'='accepted'
       AND (lower(btrim(t.translation))=lower(btrim(txt)) OR
           (ref IS NOT NULL AND t.enrichment_evidence->>'sense_ref'=ref))
   ) THEN RAISE EXCEPTION 'M301 retained second sense conflicts with primary' USING ERRCODE='P3017'; END IF;
   RETURN;
 END IF;
 IF ex THEN PERFORM 1 FROM public.expression_catalog WHERE id=k FOR UPDATE;
 ELSE PERFORM 1 FROM public.lexemes WHERE id=k FOR UPDATE; END IF;
 IF lang IS NULL OR lang NOT IN ('uk','en') OR nullif(btrim(txt),'') IS NULL OR jsonb_array_length(p)<>1 OR (p#>>'{0,translation_rank}') IS DISTINCT FROM '1'
   OR ev#>>'{review,status}' IS DISTINCT FROM 'accepted' OR ref IS NULL
   OR ev#>>'{main_sense,expected_ref}' IS DISTINCT FROM ref
   OR ev#>>'{main_sense,accepted_ref}' IS DISTINCT FROM ref
   OR ev#>>'{main_sense,g7}' IS DISTINCT FROM 'review:second_as_main'
 THEN RAISE EXCEPTION 'review' USING ERRCODE='P3010'; END IF;
 IF x IS NULL THEN
   IF ev#>'{review,approved_proposal,missing}' IS DISTINCT FROM
     jsonb_build_array(CASE WHEN lang='uk' THEN 'translation_ua' ELSE 'translation_en' END)
   THEN RAISE EXCEPTION 'M301 example omitted' USING ERRCODE='P3016'; END IF;
 ELSIF (ev#>'{review,approved_proposal,missing}') NOT IN
    (jsonb_build_array(CASE WHEN lang='uk' THEN 'translation_ua' ELSE 'translation_en' END,'example'),
     jsonb_build_array('example',CASE WHEN lang='uk' THEN 'translation_ua' ELSE 'translation_en' END))
   OR x#>'{enrichment_evidence,review}' IS DISTINCT FROM ev->'review'
   OR nullif(x->>'example_text','') IS NULL OR nullif(x->>'translation_uk','') IS NULL
   OR x->>'example_text' IS DISTINCT FROM ev#>>'{review,approved_proposal,answer,example_nb}'
   OR x->>'translation_uk' IS DISTINCT FROM ev#>>'{review,approved_proposal,answer,example_translation_ua}'
   OR x#>>'{enrichment_evidence,example_highlights,nb,text}' IS DISTINCT FROM x->>'example_text'
   OR x#>>'{enrichment_evidence,example_highlights,uk,text}' IS DISTINCT FROM x->>'translation_uk'
 THEN RAISE EXCEPTION 'example mismatch' USING ERRCODE='P3016'; END IF;
 FOR z IN SELECT t.* FROM public.entity_translations t
  WHERE ((ex AND t.expression_id=k) OR (NOT ex AND t.lexeme_id=k AND t.expression_id IS NULL))
    AND t.language_code=lang AND t.source='ai_fallback' AND t.translation_type IN ('primary','expression_primary')
  ORDER BY t.id FOR UPDATE LOOP
  n:=n+1;
  IF z.translation_rank=1 THEN a:=z; ELSIF z.translation_rank=2 THEN b:=z; END IF;
 END LOOP;
 IF n<>2 OR a.id IS NULL OR b.id IS NULL OR a.translation_type IS DISTINCT FROM b.translation_type
  OR a.enrichment_evidence#>>'{review,status}' IS DISTINCT FROM 'accepted'
  OR b.enrichment_evidence#>>'{review,status}' IS DISTINCT FROM 'accepted'
  OR coalesce(a.enrichment_evidence->>'g7_unconfirmed','false') <> 'false'
  OR coalesce(b.enrichment_evidence->>'g7_unconfirmed','false') <> 'false'
  OR nullif(a.enrichment_evidence->>'sense_ref','') IS NULL
  OR nullif(b.enrichment_evidence->>'sense_ref','') IS NULL
  OR a.enrichment_evidence->>'sense_ref' = b.enrichment_evidence->>'sense_ref'
  OR lower(btrim(a.translation))=lower(btrim(b.translation)) THEN RAISE EXCEPTION 'ambiguous' USING ERRCODE='P3011'; END IF;
 IF a.translation=txt AND a.enrichment_evidence->>'sense_ref'=ref AND a.enrichment_evidence=ev THEN
   RAISE EXCEPTION 'stale swap' USING ERRCODE='P3012';
 ELSIF b.translation=txt AND b.enrichment_evidence->>'sense_ref'=ref
   AND ev#>'{main_sense,offered_refs}' @> jsonb_build_array(ref,a.enrichment_evidence->>'sense_ref') THEN
   -- Move old A to rank 2 with its own evidence, then let M300 replace only the promoted B.
   UPDATE public.entity_translations SET translation_rank=3-translation_rank WHERE id IN (a.id,b.id);
 ELSE RAISE EXCEPTION 'mismatch' USING ERRCODE='P3012'; END IF;
END $write$;
CREATE OR REPLACE FUNCTION private.d10_m301_after(k uuid, ex boolean, p jsonb) RETURNS void LANGUAGE plpgsql SET search_path TO pg_catalog AS $write$
DECLARE
 lang text := p#>>'{0,language_code}';
 ev jsonb := p#>'{0,enrichment_evidence}';
 ref text := nullif(ev->>'sense_ref','');
 txt text := p#>>'{0,translation}';
 card uuid:=k;
BEGIN
 IF ex THEN SELECT lexeme_id INTO STRICT card FROM public.expression_catalog WHERE id=k; END IF;
 IF card IS NULL THEN RAISE EXCEPTION 'unlinked card'; END IF;
 IF NOT EXISTS (SELECT 1 FROM public.d10_card_translation_basis_v1(ARRAY[card]) t
    WHERE t.language_code<>lang AND private.d10_m301_pair(ex,lang,txt,ref,ev,t.language_code,t.source,t.entry_id,t.value,t.sense_ref) IS TRUE)
 THEN RAISE EXCEPTION 'M301 partner changed or not confirmed' USING ERRCODE='P3013'; END IF;
 IF NOT EXISTS (SELECT 1 FROM public.d10_card_translation_basis_v1(ARRAY[card]) t
    WHERE t.language_code=lang AND t.sense_ref=ref AND t.value=txt)
 THEN RAISE EXCEPTION 'M301 displayed value or sense mismatch' USING ERRCODE='P3014'; END IF;
 IF EXISTS (SELECT 1 FROM private.d10_card_example_candidates_v1(ARRAY[card]) c
    WHERE c.display_priority IS NOT NULL AND ((c.basis_sense_ref IS NOT NULL AND c.basis_sense_ref IS DISTINCT FROM ref) OR
      coalesce(c.enrichment_evidence->>'sense_ref',c.enrichment_evidence#>>'{review,approved_proposal,answer,sense_refs,0}') IS DISTINCT FROM ref))
 OR ((ev#>'{review,approved_proposal,missing}') ? 'example' AND NOT EXISTS (SELECT 1 FROM private.d10_card_example_candidates_v1(ARRAY[card]) c
    WHERE c.display_priority=0 AND c.example_text=ev#>>'{review,approved_proposal,answer,example_nb}'
      AND c.translation_uk=ev#>>'{review,approved_proposal,answer,example_translation_ua}'
      AND c.enrichment_evidence->'review'=ev->'review'))
 THEN
   RAISE EXCEPTION 'M301 incompatible or missing displayed example' USING ERRCODE='P3015'; END IF;
END $write$;
REVOKE ALL ON FUNCTION private.d10_m301_pair(boolean,text,text,text,jsonb,text,text,text,text,text) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION private.d10_m301_prepare(uuid,boolean,jsonb,jsonb) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION private.d10_m301_after(uuid,boolean,jsonb) FROM PUBLIC, anon, authenticated, service_role;

 fn:='public.d10_publish_word_guarded_v1(uuid,jsonb,jsonb)'::regprocedure;
 SELECT md5(replace(prosrc,chr(13),'')),replace(pg_get_functiondef(oid),chr(13),'') INTO STRICT h,ddl FROM pg_proc WHERE oid=fn;
 IF h='9a43af6f2173a01c4def5d29adc66f26' THEN
   a:=replace($old$  IF v_tr IS NOT NULL THEN$old$,chr(13),'');
   b:=replace($new$  IF jsonb_array_length((v_tr->'rows'))=1 THEN
    PERFORM private.d10_m301_prepare(p_lexeme_id,false,(v_tr->'rows'),v_ex->'row');
  END IF;
  IF v_tr IS NOT NULL THEN$new$,chr(13),'');
   IF array_length(string_to_array(ddl,a),1) IS DISTINCT FROM 2 THEN RAISE EXCEPTION 'M301 anchor mismatch %',fn; END IF;
   ddl:=replace(ddl,a,b);
   a:=replace($old$  RETURN jsonb_build_object('ok'$old$,chr(13),'');
   b:=replace($new$  IF (v_tr->'rows')#>>'{0,enrichment_evidence,main_sense,g7}'='review:second_as_main' THEN
    PERFORM private.d10_m301_after(p_lexeme_id,false,(v_tr->'rows'));
  END IF;
  RETURN jsonb_build_object('ok'$new$,chr(13),'');
   IF array_length(string_to_array(ddl,a),1) IS DISTINCT FROM 2 THEN RAISE EXCEPTION 'M301 anchor mismatch %',fn; END IF;
   ddl:=replace(ddl,a,b);
   EXECUTE ddl;
 END IF;
 IF (SELECT md5(replace(prosrc,chr(13),'')) FROM pg_proc WHERE oid=fn) IS DISTINCT FROM 'ddbff9b996e24106fc48d8212e220f88'
 THEN RAISE EXCEPTION 'M301 unexpected body %',fn; END IF;

 fn:='public.d10_publish_expression_guarded_v1(uuid,text,jsonb,jsonb,jsonb,jsonb)'::regprocedure;
 SELECT md5(replace(prosrc,chr(13),'')),replace(pg_get_functiondef(oid),chr(13),'') INTO STRICT h,ddl FROM pg_proc WHERE oid=fn;
 IF h='b5d674bfb3976f1ca9f09c95e8fb69a1' THEN
   a:=replace($old$  IF p_variant = 'v2'$old$,chr(13),'');
   b:=replace($new$  IF p_variant='v5' AND jsonb_array_length(p_translations)=1 THEN
    PERFORM private.d10_m301_prepare(p_expression_id,true,p_translations,p_example);
  END IF;
  IF p_variant = 'v2'$new$,chr(13),'');
   IF array_length(string_to_array(ddl,a),1) IS DISTINCT FROM 2 THEN RAISE EXCEPTION 'M301 anchor mismatch %',fn; END IF;
   ddl:=replace(ddl,a,b);
   a:=replace($old$  IF p_continuation IS NOT NULL THEN
    UPDATE$old$,chr(13),'');
   b:=replace($new$  IF p_variant='v5' AND p_translations#>>'{0,enrichment_evidence,main_sense,g7}'='review:second_as_main' THEN
    PERFORM private.d10_m301_after(p_expression_id,true,p_translations);
  END IF;
  IF p_continuation IS NOT NULL THEN
    UPDATE$new$,chr(13),'');
   IF array_length(string_to_array(ddl,a),1) IS DISTINCT FROM 2 THEN RAISE EXCEPTION 'M301 anchor mismatch %',fn; END IF;
   ddl:=replace(ddl,a,b);
   EXECUTE ddl;
 END IF;
 IF (SELECT md5(replace(prosrc,chr(13),'')) FROM pg_proc WHERE oid=fn) IS DISTINCT FROM 'cabca494608b8455b7121e5fd8dcd0f9'
 THEN RAISE EXCEPTION 'M301 unexpected body %',fn; END IF;
END;
$m301$;
