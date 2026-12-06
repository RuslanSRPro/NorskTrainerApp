-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid
CREATE OR REPLACE FUNCTION public.d10_synonym_prepare_for_job_v1(p_job_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE r record; n integer:=0; v jsonb;
BEGIN
 WITH changed AS (
  SELECT DISTINCT 'lexeme'::text kind,l.id,lower(btrim(l.lemma)) norm,l.id card_id,l.verification_status,l.dictionary_status
  FROM public.lexeme_processing_items i JOIN public.lexemes l ON l.id=i.lexeme_id
  WHERE i.job_id=p_job_id AND i.status='done' AND l.pos NOT IN ('unknown','expression')
   AND coalesce(i.result_summary->>'promotion_status','')<>'not_promoted'
  UNION
  SELECT DISTINCT 'expression',x.id,lower(btrim(x.lemma)),x.lexeme_id,x.verification_status,'active'
  FROM public.lexeme_processing_items i JOIN public.expression_catalog x ON x.id=i.expression_id
  WHERE i.job_id=p_job_id AND i.status='done'
   AND coalesce(i.result_summary->>'promotion_status','')<>'not_promoted'
 ), ready AS (
  SELECT a.* FROM changed a WHERE a.dictionary_status='active'
   AND a.verification_status IN ('multi_source','usage_verified','authoritative','verified','source_verified','multi_source_verified')
   AND EXISTS(SELECT 1 FROM public.get_canonical_lexeme_translations_v1(ARRAY[a.card_id]) t
    WHERE t.language_code='uk' AND nullif(btrim(t.translation),'') IS NOT NULL)
   AND EXISTS(SELECT 1 FROM public.get_canonical_lexeme_translations_v1(ARRAY[a.card_id]) t
    WHERE t.language_code='en' AND nullif(btrim(t.translation),'') IS NOT NULL)
 )
 UPDATE public.synonym_candidate_queue c SET dispatch_status='skipped_ready',
  target_entity_ids=public.d10_synonym_target_entities_v1(lower(btrim(c.target_text)),c.target_kind),
  stage1_status='waiting_enrichment',enrichment_done_at=now(),updated_at=now(),
  verification_evidence=(coalesce(c.verification_evidence,'{}'::jsonb)-'enrichment_blocked'-'enrichment_block_reason')
    ||jsonb_build_object('ready_after_analysis',p_job_id)
 WHERE c.source_active AND c.dispatch_status IN ('deferred_depth','not_dispatchable','pending','awaiting_parent')
 AND EXISTS(SELECT 1 FROM ready a WHERE a.kind=c.target_kind AND a.norm=lower(btrim(c.target_text)));

 FOR r IN
  WITH cards AS (
   SELECT lexeme_id id FROM public.lexeme_processing_items WHERE job_id=p_job_id AND lexeme_id IS NOT NULL
   UNION SELECT expression_id FROM public.lexeme_processing_items WHERE job_id=p_job_id AND expression_id IS NOT NULL
  ), names AS (
   SELECT 'lexeme'::text kind,lower(btrim(l.lemma)) norm FROM cards a JOIN public.lexemes l ON l.id=a.id
   UNION SELECT 'expression',lower(btrim(x.lemma)) FROM cards a JOIN public.expression_catalog x ON x.id=a.id
  )
  SELECT c.id FROM public.synonym_candidate_queue c
  WHERE c.source_active AND c.dispatch_status IN ('enrichment_done','skipped_ready')
   AND (c.source_job_id=p_job_id OR c.child_job_id=p_job_id OR c.source_entity_id IN (SELECT id FROM cards)
    OR EXISTS(SELECT 1 FROM jsonb_array_elements(c.target_entity_ids) e WHERE (e->>'id')::uuid IN (SELECT id FROM cards))
    OR EXISTS(SELECT 1 FROM names a WHERE a.kind=c.target_kind AND a.norm=lower(btrim(c.target_text))))
 LOOP
  PERFORM public.d10_synonym_enqueue_refresh_v1(r.id,p_job_id,'analysis_completed');n:=n+1;
 END LOOP;
 v:=public.d10_synonym_drain_refresh_v1(50);
 RETURN jsonb_build_object('ok',true,'candidates',n,'refresh',v);
END $function$
