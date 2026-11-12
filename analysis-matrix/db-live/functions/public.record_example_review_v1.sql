-- live definition (pg_get_functiondef), overloads: 

-- args: p_example_id uuid, p_lexeme_id uuid, p_lemma text, p_pos text, p_example_nb text, p_translation_uk text, p_expected_updated_at timestamp with time zone, p_article_id text, p_decision jsonb
CREATE OR REPLACE FUNCTION public.record_example_review_v1(p_example_id uuid, p_lexeme_id uuid, p_lemma text, p_pos text, p_example_nb text, p_translation_uk text, p_expected_updated_at timestamp with time zone, p_article_id text, p_decision jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE l public.lexemes%rowtype;e public.entity_examples%rowtype;
 c jsonb:=p_decision->'context';b jsonb:=p_decision->'manual_binding';
 k text:=p_decision->>'kind';s text:=p_decision->>'status';v_history bigint;v_snapshot uuid;
BEGIN
 IF NOT coalesce(p_example_id IS NOT NULL AND p_lexeme_id IS NOT NULL AND p_expected_updated_at IS NOT NULL
 AND p_article_id ~ '^[0-9]+$' AND p_example_nb ~ '[[:alpha:]]' AND p_translation_uk ~ '[[:alpha:]]'
 AND k IN ('ai','manual') AND s IN ('accepted','rejected')
 AND length(btrim(p_decision->>'reason')) BETWEEN 1 AND 4000
 AND c->>'dictionary'='bm' AND c->>'article_id'=p_article_id AND c->>'lemma'=p_lemma AND c->>'pos'=p_pos
 AND jsonb_typeof(c->'definitions')='array' AND c->'definitions'<>'[]'::jsonb
 AND p_decision->>'example_nb'=p_example_nb AND p_decision->>'translation_uk'=p_translation_uk,false) THEN
 RAISE EXCEPTION 'EXAMPLE_REVIEW_INPUT_INVALID';END IF;
 IF k='manual' AND NOT coalesce(
 length(btrim(p_decision->>'reviewer')) BETWEEN 1 AND 200
 AND jsonb_typeof(p_decision->'references')='array' AND jsonb_array_length(p_decision->'references') BETWEEN 1 AND 10
 AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(p_decision->'references') r WHERE jsonb_typeof(r)<>'string' OR r#>>'{}' !~ '^https://')
 AND b->>'version'='d10_example_audit_v1' AND b->>'kind'='manual_example'
 AND b->>'lexeme_id'=p_lexeme_id::text AND b->'expression_id'='null'::jsonb
 AND b->>'lemma'=p_lemma AND b->>'pos'=p_pos AND b->>'dictionary'='bm' AND b->>'article_id'=p_article_id
 AND b->>'language_code'='nb' AND b->>'translation_language_code'='uk'
 AND b->>'value'=btrim(p_example_nb) AND b->>'translation_value'=btrim(p_translation_uk),false)
 THEN RAISE EXCEPTION 'EXAMPLE_MANUAL_PROOF_INVALID';END IF;
 IF k='ai' AND s='rejected' AND NOT coalesce(
 p_decision->'review'->>'status'='rejected' AND p_decision->'review'->>'reason'=p_decision->>'reason'
 AND p_decision->'review'->>'stage' IN ('model_review','source_constraint'),false)
 THEN RAISE EXCEPTION 'EXAMPLE_AI_REJECTION_INVALID';END IF;
 SELECT * INTO l FROM public.lexemes WHERE id=p_lexeme_id FOR SHARE;
 IF NOT FOUND OR l.lemma IS DISTINCT FROM p_lemma OR l.pos IS DISTINCT FROM p_pos THEN RAISE EXCEPTION 'EXAMPLE_REVIEW_LEXEME_CHANGED';END IF;
 SELECT ms.id INTO v_snapshot FROM private.authoritative_morphology_snapshots_v2 ms
 WHERE ms.lexeme_id=l.id AND ms.is_active AND ms.is_complete AND ms.state='ready'
 AND ms.requested_pos=l.pos AND ms.normalized_query=lower(btrim(l.lemma))
 AND 'bm'=any(ms.dictionaries) AND p_article_id::bigint=any(ms.source_article_ids)
 AND ms.finalized_at IS NOT NULL AND ms.superseded_at IS NULL
 AND ms.expected_article_count>0 AND ms.fetched_article_count=ms.expected_article_count FOR SHARE;
 IF v_snapshot IS NULL THEN RAISE EXCEPTION 'EXAMPLE_REVIEW_SOURCE_CHANGED';END IF;
 SELECT * INTO e FROM public.entity_examples WHERE id=p_example_id FOR UPDATE;
 IF NOT FOUND OR e.lexeme_id IS DISTINCT FROM p_lexeme_id OR e.expression_id IS NOT NULL
 OR e.source IS DISTINCT FROM 'ai_fallback' OR e.language_code IS DISTINCT FROM 'nb'
 OR e.example_text IS DISTINCT FROM p_example_nb OR e.translation_uk IS DISTINCT FROM p_translation_uk
 OR e.updated_at IS DISTINCT FROM p_expected_updated_at THEN RAISE EXCEPTION 'EXAMPLE_REVIEW_ROW_CHANGED';END IF;
 IF k='ai' AND s='accepted' THEN
 IF p_decision->'evidence'->'review'->>'reason' IS DISTINCT FROM p_decision->>'reason'
 OR p_decision->'evidence'->'review'->'approved_proposal'->'context' IS DISTINCT FROM c THEN RAISE EXCEPTION 'EXAMPLE_REVIEW_AI_PROOF_CHANGED';END IF;
 PERFORM public.bind_reviewed_ai_example_v1(p_example_id,p_lexeme_id,p_lemma,p_pos,p_example_nb,p_translation_uk,p_expected_updated_at,p_article_id,p_decision->'evidence');
 END IF;
 IF k='manual' AND p_decision->'prior_ai_rejection' IS NOT NULL AND p_decision->'prior_ai_rejection'<>'null'::jsonb THEN
 IF NOT coalesce(p_decision->'prior_ai_rejection'->>'origin'='user_supplied_report'
 AND p_decision->'prior_ai_rejection'->>'report_sha256' ~ '^[A-Fa-f0-9]{64}$'
 AND p_decision->'prior_ai_rejection'->'review'->>'status'='rejected'
 AND p_decision->'prior_ai_rejection'->'review'->>'stage' IN ('model_review','source_constraint')
 AND length(btrim(p_decision->'prior_ai_rejection'->'review'->>'reason')) BETWEEN 1 AND 4000,false)
 THEN RAISE EXCEPTION 'EXAMPLE_PRIOR_REJECTION_INVALID';END IF;
 INSERT INTO private.example_review_history_v1(example_id,lexeme_id,lemma,pos,article_id,example_nb,translation_uk,kind,status,reason,context,decision,prior_evidence)
 VALUES(p_example_id,p_lexeme_id,p_lemma,p_pos,p_article_id,p_example_nb,p_translation_uk,'ai','rejected',
 p_decision->'prior_ai_rejection'->'review'->>'reason',c,
 jsonb_build_object('kind','ai','status','rejected','context',c,'example_nb',p_example_nb,'translation_uk',p_translation_uk,
 'review',p_decision->'prior_ai_rejection'->'review','import_provenance',(p_decision->'prior_ai_rejection')-'review'),e.enrichment_evidence);
 END IF;
 INSERT INTO private.example_review_history_v1(example_id,lexeme_id,lemma,pos,article_id,example_nb,translation_uk,kind,status,reason,context,decision,prior_evidence)
 VALUES(p_example_id,p_lexeme_id,p_lemma,p_pos,p_article_id,p_example_nb,p_translation_uk,k,s,p_decision->>'reason',c,p_decision,e.enrichment_evidence) RETURNING id INTO v_history;
 RETURN jsonb_build_object('example_id',p_example_id,'history_id',v_history,'kind',k,'status',s,'metadata_updated',k='ai' AND s='accepted');
END;$function$
