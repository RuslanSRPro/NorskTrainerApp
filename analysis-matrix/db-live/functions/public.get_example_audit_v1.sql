-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid, p_lexeme_ids uuid[]
CREATE OR REPLACE FUNCTION public.get_example_audit_v1(p_job_id uuid, p_lexeme_ids uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE result jsonb;n integer;
BEGIN
 IF p_job_id IS NULL OR p_lexeme_ids IS NULL OR cardinality(p_lexeme_ids)>200 OR array_position(p_lexeme_ids,NULL) IS NOT NULL THEN RAISE EXCEPTION 'REPORT_EXAMPLE_IDS_INVALID';END IF;
 IF EXISTS(SELECT 1 FROM unnest(p_lexeme_ids) x WHERE NOT EXISTS(SELECT 1 FROM public.lexeme_processing_items i WHERE i.job_id=p_job_id AND i.lexeme_id=x)) THEN RAISE EXCEPTION 'REPORT_EXAMPLE_SCOPE_CHANGED';END IF;
 SELECT count(*) INTO n FROM public.entity_examples e WHERE e.lexeme_id=any(p_lexeme_ids) AND e.expression_id IS NULL AND e.language_code='nb';
 IF n>5000 THEN RAISE EXCEPTION 'REPORT_EXAMPLE_SCOPE_TOO_LARGE';END IF;
 SELECT jsonb_build_object('version','d10_example_audit_v1','captured_at',now(),'lexemes',coalesce(jsonb_agg(entry ORDER BY entry->>'id'),'[]'::jsonb)) INTO result FROM (
 SELECT jsonb_build_object('id',l.id,'lemma',l.lemma,'pos',l.pos,'article_ids',coalesce((SELECT jsonb_agg(DISTINCT a::text) FROM private.authoritative_morphology_snapshots_v2 ms CROSS JOIN LATERAL unnest(ms.source_article_ids) a WHERE ms.lexeme_id=l.id AND ms.is_active AND ms.is_complete AND ms.state='ready' AND ms.requested_pos=l.pos AND ms.normalized_query=lower(btrim(l.lemma)) AND 'bm'=any(ms.dictionaries) AND ms.finalized_at IS NOT NULL AND ms.superseded_at IS NULL AND ms.expected_article_count>0 AND ms.fetched_article_count=ms.expected_article_count),'[]'::jsonb),
 'examples',coalesce((SELECT jsonb_agg(to_jsonb(e)||jsonb_build_object('selected_for_display',e.id=chosen.id,'history',coalesce((SELECT jsonb_agg(to_jsonb(h) ORDER BY h.id DESC) FROM private.example_review_history_v1 h WHERE h.example_id=e.id AND h.lexeme_id=l.id AND h.lemma=l.lemma AND h.pos=l.pos AND h.example_nb=e.example_text AND h.translation_uk=e.translation_uk),'[]'::jsonb)) ORDER BY e.id)
 FROM public.entity_examples e WHERE e.lexeme_id=l.id AND e.expression_id IS NULL AND e.language_code='nb'),'[]'::jsonb)) AS entry
 FROM public.lexemes l LEFT JOIN public.get_canonical_lexeme_examples_v1(p_lexeme_ids) chosen ON chosen.lexeme_id=l.id WHERE l.id=any(p_lexeme_ids)
 ) q;
 RETURN result;
END;$function$
