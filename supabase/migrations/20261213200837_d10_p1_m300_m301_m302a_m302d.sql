SET LOCAL lock_timeout='1500ms'; SET LOCAL statement_timeout='30s';
DO $pre$ DECLARE r record; BEGIN
 FOR r IN SELECT * FROM (VALUES ('private.d10_card_example_candidates_v1(uuid[])','f0e9603b127487828efdd3761dcc2289'),('public.d10_publish_expression_enrichment_v5(uuid, jsonb, jsonb)','b18d6151090d75d09a1fc39bcce707f5'),('public.d10_publish_expression_guarded_v1(uuid, text, jsonb, jsonb, jsonb, jsonb)','799d44611a75e65aec2617ede334710b'),('public.d10_publish_word_guarded_v1(uuid, jsonb, jsonb)','7195ee4e140b47c240f6790b9754f855'),('public.d10_publish_word_translations_v1(uuid, jsonb)','8fec3bd29555b945339b7d717742c28f'),('public.get_card_help_bundle_v1(uuid[])','865312debb34f581df59cc17e0a03526')) v(sig,h) LOOP
 IF md5(pg_get_functiondef(to_regprocedure(r.sig))) IS DISTINCT FROM r.h THEN RAISE EXCEPTION 'P1 unexpected baseline %',r.sig; END IF;
 END LOOP;
 IF EXISTS (select from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('private','public') and p.proname in ('d10_m301_pair','d10_m301_prepare','d10_m301_after','d10_card_last_analysis_v1')) THEN RAISE EXCEPTION 'P1 helpers exist'; END IF;
END $pre$;
-- M300. Both replacements are atomic. No content rewrite.
DO $migration$
DECLARE
  fn regprocedure;
  body text;
  ddl text;
  a text;
  b text;
BEGIN

  fn := 'public.d10_publish_expression_enrichment_v5(uuid,jsonb,jsonb)'::regprocedure;
  SELECT replace(prosrc, chr(13), ''), replace(pg_get_functiondef(oid), chr(13), '')
    INTO STRICT body, ddl FROM pg_proc WHERE oid = fn;
  IF md5(body) <> 'c809b81388363c4e7ce537e1f36dcbc2' THEN
    RAISE EXCEPTION 'M300 unexpected body for %', fn;
  END IF;
  a := replace($old$DELETE FROM public.entity_translations WHERE expression_id = p_expression_id AND source = 'ai_fallback'
    AND language_code = ANY (v_langs) AND translation_type IN ('primary', 'expression_primary');$old$, chr(13), '');
  b := replace($new$DELETE FROM public.entity_translations WHERE expression_id = p_expression_id AND source = 'ai_fallback'
    AND language_code = ANY (v_langs) AND translation_type IN ('primary', 'expression_primary')
    AND NOT (
      jsonb_array_length(p_translations) = 1
      AND coalesce((p_translations -> 0 ->> 'translation_rank')::integer, 1) = 1
      AND translation_rank IS NOT DISTINCT FROM 2
      AND (enrichment_evidence #>> '{review,status}') IS NOT DISTINCT FROM 'accepted'
    );$new$, chr(13), '');
  IF array_length(string_to_array(ddl, a), 1) IS DISTINCT FROM 2 THEN
    RAISE EXCEPTION 'M300 missing or repeated DELETE for %', fn;
  END IF;
  EXECUTE replace(ddl, a, b);
  IF (SELECT md5(replace(prosrc, chr(13), '')) FROM pg_proc WHERE oid = fn)
       IS DISTINCT FROM '5285787ecde26d194cfca340c1e25c63' THEN
    RAISE EXCEPTION 'M300 verification failed for %', fn;
  END IF;

  fn := 'public.d10_publish_word_translations_v1(uuid,jsonb)'::regprocedure;
  SELECT replace(prosrc, chr(13), ''), replace(pg_get_functiondef(oid), chr(13), '')
    INTO STRICT body, ddl FROM pg_proc WHERE oid = fn;
  IF md5(body) <> '568f4c344b39113b818a263405e29db0' THEN
    RAISE EXCEPTION 'M300 unexpected body for %', fn;
  END IF;
  a := replace($old$DELETE FROM public.entity_translations t
  WHERE t.lexeme_id = p_lexeme_id AND t.expression_id IS NULL AND t.source = 'ai_fallback'
    AND t.translation_type IN ('primary', 'expression_primary') AND t.language_code = ANY (v_langs);$old$, chr(13), '');
  b := replace($new$DELETE FROM public.entity_translations t
  WHERE t.lexeme_id = p_lexeme_id AND t.expression_id IS NULL AND t.source = 'ai_fallback'
    AND t.translation_type IN ('primary', 'expression_primary') AND t.language_code = ANY (v_langs)
    AND NOT (
      jsonb_array_length(p_rows) = 1
      AND coalesce((p_rows -> 0 ->> 'translation_rank')::integer, 1) = 1
      AND t.translation_rank IS NOT DISTINCT FROM 2
      AND (t.enrichment_evidence #>> '{review,status}') IS NOT DISTINCT FROM 'accepted'
    );$new$, chr(13), '');
  IF array_length(string_to_array(ddl, a), 1) IS DISTINCT FROM 2 THEN
    RAISE EXCEPTION 'M300 missing or repeated DELETE for %', fn;
  END IF;
  EXECUTE replace(ddl, a, b);
  IF (SELECT md5(replace(prosrc, chr(13), '')) FROM pg_proc WHERE oid = fn)
       IS DISTINCT FROM '363a8c9b919c95809eea58bd7f95722c' THEN
    RAISE EXCEPTION 'M300 verification failed for %', fn;
  END IF;
END;
$migration$;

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

-- M302a. Same signature, privileges and owner. Reject unreviewed baseline drift.
DO $check$
BEGIN
  IF (SELECT md5(replace(prosrc, chr(13), '')) FROM pg_proc
      WHERE oid='private.d10_card_example_candidates_v1(uuid[])'::regprocedure)
      IS DISTINCT FROM 'f3ba0c9e308edba44f1027918471940b' THEN
    RAISE EXCEPTION 'M302A unexpected candidate function; compare deployed definition before applying';
  END IF;
END
$check$;

CREATE OR REPLACE FUNCTION private.d10_card_example_candidates_v1(p_lexeme_ids uuid[])
 RETURNS TABLE(lexeme_id uuid, id uuid, expression_id uuid, language_code text, example_text text, translation_uk text, source text, enrichment_evidence jsonb, updated_at timestamp with time zone, translated boolean, sense_class text, display_priority integer, basis_value text, basis_sense_ref text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  WITH basis_all AS MATERIALIZED (SELECT * FROM public.d10_card_translation_basis_v1(p_lexeme_ids))
  SELECT scoped.id::uuid, c.id::uuid, c.expression_id::uuid, c.language_code::text, c.example_text::text, c.translation_uk::text,
    c.source::text, c.enrichment_evidence::jsonb, c.updated_at, c.translated, c.sense_class,
    CASE WHEN c.sense_class = 'own' AND c.translated THEN 0
         WHEN c.sense_class = 'checked' AND c.translated THEN 1
         WHEN c.sense_class = 'own' THEN 2
         -- C-1127 v6: a dictionary sentence of unknown sense WITHOUT a Ukrainian sentence is shown last (it claims no
         -- translation; 790: 994 cards - mostly expressions with the examples of their own Ordbokene article - had
         -- lost their only example with v4). A translated pair of unknown sense and an AI example stay hidden until checked.
         WHEN c.sense_class = 'unknown' AND NOT c.translated AND c.source <> 'ai_fallback'
              -- M302a: unbound legacy rows keep v6. Never use the unknown
              -- fallback for a new multi-section or unassigned quote.
              AND (c.binding IS NULL OR
                   (c.binding->>'group_count' = '1' AND c.binding->'refs' <> '[]'::jsonb AND basis.sense_ref IS NULL))
           THEN 3 END,
    basis.value, basis.sense_ref
  FROM (SELECT DISTINCT u.id FROM unnest(p_lexeme_ids) AS u(id)) requested
  JOIN public.lexemes scoped ON scoped.id = requested.id
  LEFT JOIN LATERAL (
    SELECT b.* FROM basis_all b WHERE b.lexeme_id = scoped.id
    ORDER BY CASE b.language_code WHEN 'uk' THEN 0 ELSE 1 END LIMIT 1
  ) basis ON true
  JOIN LATERAL (
    SELECT e.*, bnd.binding,
      coalesce(e.translation_uk ~ '[[:alpha:]]' AND e.translation_uk !~* '^[[:space:]]*(https?://|<)', false) AS translated,
      CASE
        -- a manually verified example is the card's own
        WHEN e.source = 'manual_verified' THEN 'own'
        -- a card without a shown translation: nothing to compare with (the example stands alone, as before)
        WHEN basis.value IS NULL THEN 'own'
        -- Evidence about the source sentence alone never approves a translation.
        WHEN bnd.binding IS NOT NULL AND basis.sense_ref IS NOT NULL
             AND split_part(basis.sense_ref, ':', 1) = 'ordbokene'
             AND split_part(basis.sense_ref, ':', 2) = e.enrichment_evidence->>'article_id'
             AND jsonb_typeof(bnd.binding->'refs') = 'array' AND bnd.binding->'refs' <> '[]'::jsonb
             AND NOT ((bnd.binding->'refs') ? basis.sense_ref) THEN 'other'
        -- the finest address first: a sense reference on both sides decides (also inside one Lexin entry)
        WHEN bnd.binding IS NULL AND basis.sense_ref IS NOT NULL AND r.ref IS NOT NULL
             AND (e.source <> 'ai_fallback' OR e.enrichment_evidence->'review'->>'status' = 'accepted')
          THEN CASE WHEN r.ref = basis.sense_ref THEN 'own' ELSE 'other' END
        -- a Lexin translation of the card and a Lexin example: the same entry
        WHEN basis.source = 'lexin' AND basis.entry_id IS NOT NULL AND e.source = 'lexin'
          THEN CASE WHEN e.source_entry_id::text = basis.entry_id THEN 'own' ELSE 'other' END
        -- an accepted AI example made for the card's shown translation
        WHEN e.source = 'ai_fallback' AND e.enrichment_evidence->'review'->>'status' = 'accepted'
             AND e.enrichment_evidence #>> ARRAY['review','approved_proposal','answer',
                   CASE basis.language_code WHEN 'uk' THEN 'translation_ua' ELSE 'translation_en' END,'0'] = basis.value THEN 'own'
        -- no address: the stored check of THIS pair against THIS card translation and sense
        WHEN e.enrichment_evidence->'card_sense_check'->>'card_translation' = basis.value
             AND coalesce(e.enrichment_evidence->'card_sense_check'->>'card_sense_ref', '') = coalesce(basis.sense_ref, '')
             AND btrim(e.enrichment_evidence->'card_sense_check'->>'example_nb') = btrim(e.example_text)
             AND btrim(coalesce(e.enrichment_evidence->'card_sense_check'->>'translation_uk', '')) = btrim(coalesce(e.translation_uk, ''))
          THEN CASE e.enrichment_evidence->'card_sense_check'->>'status' WHEN 'accepted' THEN 'checked'
                    WHEN 'refused' THEN 'refused' ELSE 'unknown' END
        WHEN bnd.binding IS NOT NULL AND basis.sense_ref IS NOT NULL
             AND jsonb_typeof(bnd.binding->'refs') = 'array'
             AND (bnd.binding->'refs') ? basis.sense_ref
             AND nullif(btrim(e.translation_uk),'') IS NULL THEN 'own'
        ELSE 'unknown'
      END AS sense_class
    FROM (
      -- the card's own examples and those of its catalog entries, as two indexed branches (C-1127 speed)
      SELECT e1.* FROM public.entity_examples e1 WHERE e1.lexeme_id = scoped.id AND e1.expression_id IS NULL
      UNION ALL
      SELECT e2.* FROM public.expression_catalog x JOIN public.entity_examples e2 ON e2.expression_id = x.id
      WHERE x.lexeme_id = scoped.id AND e2.lexeme_id IS NULL
    ) e
    CROSS JOIN LATERAL (SELECT CASE WHEN e.source = 'ordbokene' AND e.expression_id IS NOT NULL
      AND e.enrichment_evidence #>> '{ordbokene_binding,version}' = '1'
      THEN e.enrichment_evidence->'ordbokene_binding' END AS binding) bnd
    CROSS JOIN LATERAL (SELECT coalesce(e.enrichment_evidence->>'sense_ref',
      e.enrichment_evidence #>> '{review,approved_proposal,answer,sense_refs,0}') AS ref) r
    WHERE NOT (coalesce(e.enrichment_evidence, '{}'::jsonb) ? 'old_example_rejection') AND e.language_code = 'nb' AND e.example_text ~ '[[:alpha:]]'
      AND e.example_text !~* '^[[:space:]]*(https?://|<)'
  ) c ON true
$function$
;

-- Latest completed analysis of this card, or accepted review of its displayed translation.
CREATE OR REPLACE FUNCTION public.d10_card_last_analysis_v1(p_card uuid)
RETURNS timestamptz
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = ''
AS $fn$
  WITH jobs AS (
    SELECT i.job_id FROM public.lexeme_processing_items i WHERE i.lexeme_id = p_card
    UNION
    SELECT i.job_id FROM public.expression_catalog x
    JOIN public.lexeme_processing_items i ON i.expression_id = x.id
    WHERE x.lexeme_id = p_card
  ), reviews AS (
    SELECT t.enrichment_evidence #>> '{review,reviewed_at}' AS stamp
    FROM public.d10_card_translation_basis_v1(ARRAY[p_card]) b
    JOIN public.entity_translations t ON t.id = b.translation_id
    WHERE t.source = 'ai_fallback'
      AND t.enrichment_evidence #>> '{review,status}' = 'accepted'
      AND EXISTS (
        SELECT 1
        FROM jsonb_array_elements_text(
          CASE WHEN jsonb_typeof(t.enrichment_evidence #> ARRAY['review','approved_proposal','answer',
            CASE b.language_code WHEN 'uk' THEN 'translation_ua' ELSE 'translation_en' END]) = 'array'
          THEN t.enrichment_evidence #> ARRAY['review','approved_proposal','answer',
            CASE b.language_code WHEN 'uk' THEN 'translation_ua' ELSE 'translation_en' END]
          ELSE '[]'::jsonb END
        ) AS approved(value)
        WHERE btrim(approved.value) = b.value
      )
  )
  SELECT greatest(
    (SELECT max(greatest(j.finished_at,
       CASE WHEN j.summary->'execution_completed' = 'true'::jsonb
              AND fin.stamp ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T'
              AND pg_input_is_valid(fin.stamp, 'timestamptz')
            THEN fin.stamp::timestamptz END))
     FROM jobs h JOIN public.lexeme_processing_jobs j ON j.id = h.job_id
     CROSS JOIN LATERAL (SELECT j.summary->>'supervisor_completed_at' AS stamp) fin
     WHERE j.status = 'completed'),
    (SELECT max(CASE WHEN stamp ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T' AND pg_input_is_valid(stamp, 'timestamptz')
                     THEN stamp::timestamptz END) FROM reviews)
  );
$fn$;

REVOKE ALL ON FUNCTION public.d10_card_last_analysis_v1(uuid) FROM PUBLIC, anon;

DO $patch$
DECLARE
  src text := pg_get_functiondef('public.get_card_help_bundle_v1(uuid[])'::regprocedure);
  anchor text := 'public.get_card_help_context_v1(l.id)';
BEGIN
  IF strpos(src, '''last_analysis_at''') > 0 THEN RETURN; END IF;
  IF array_length(string_to_array(src, anchor), 1) <> 2 THEN
    RAISE EXCEPTION 'Unexpected help bundle definition';
  END IF;
  EXECUTE replace(src, anchor,
    '(coalesce(' || anchor || ', ''{}''::jsonb) || jsonb_build_object(''last_analysis_at'', public.d10_card_last_analysis_v1(l.id)))');
END;
$patch$;
DO $p1check$
DECLARE r record;
BEGIN
 FOR r IN SELECT * FROM (VALUES
   ('private.d10_card_example_candidates_v1(uuid[])', '0cf066bd299fc216d65fe72632b2b387'),
   ('public.d10_card_last_analysis_v1(uuid)', 'd8c6c0bade59b457c7bd16e262432560'),
   ('private.d10_m301_after(uuid, boolean, jsonb)', 'b412ec61a2b9183ea4e3cd35e25c3c56'),
   ('private.d10_m301_pair(boolean, text, text, text, jsonb, text, text, text, text, text)', 'ac1f888c227dba65113a88e470c959e1'),
   ('private.d10_m301_prepare(uuid, boolean, jsonb, jsonb)', '8aa151b8522bf37f2a4e1edce0ca5b44'),
   ('public.d10_publish_expression_enrichment_v5(uuid, jsonb, jsonb)', '5285787ecde26d194cfca340c1e25c63'),
   ('public.d10_publish_expression_guarded_v1(uuid, text, jsonb, jsonb, jsonb, jsonb)', 'cabca494608b8455b7121e5fd8dcd0f9'),
   ('public.d10_publish_word_guarded_v1(uuid, jsonb, jsonb)', 'ddbff9b996e24106fc48d8212e220f88'),
   ('public.d10_publish_word_translations_v1(uuid, jsonb)', '363a8c9b919c95809eea58bd7f95722c'),
   ('public.get_card_help_bundle_v1(uuid[])', '6809fbb50f68bf137b12bf4c055aa4e5')
 ) checks(signature, expected) LOOP
  IF (SELECT md5(replace(prosrc,chr(13),'')) FROM pg_proc WHERE oid=to_regprocedure(r.signature)) IS DISTINCT FROM r.expected THEN
    RAISE EXCEPTION 'P1 post-release mismatch: %',r.signature;
  END IF;
 END LOOP;
END;
$p1check$;