-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_id uuid, p_job_id uuid, p_depth integer
CREATE OR REPLACE FUNCTION public.d10_synonym_bm_collect_lexeme_v1(p_lexeme_id uuid, p_job_id uuid, p_depth integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  l record;
  v_run uuid:=gen_random_uuid();
  v_version text;
  v_art bigint;
  v_arts bigint[];
  v_payload jsonb;
  v_forms text[];
  v_expl text;
  v_pos record;
  v_terms text[];
  v_gloss uuid;
  v_missing bigint[] := '{}';
  v_glosses integer := 0;
  v_cands integer := 0;
  v_n integer;
BEGIN
  SELECT x.id, x.lemma, x.pos INTO l FROM public.lexemes x WHERE x.id = p_lexeme_id;
  IF NOT FOUND OR coalesce(l.pos, '') NOT IN ('verb', 'noun', 'adjective', 'adverb') THEN
    RETURN jsonb_build_object('ok', true, 'skipped', 'pos');
  END IF;
  SELECT pipeline_version INTO STRICT v_version FROM public.synonym_pipeline_config WHERE singleton;
  v_arts := coalesce(public.d10_lexeme_article_ids_v1(p_lexeme_id), '{}'::bigint[]);

  FOREACH v_art IN ARRAY v_arts LOOP
    SELECT k.payload INTO v_payload FROM public.ordbokene_article_cache k
    WHERE k.article_id = v_art AND lower(k.dictionary_code) = 'bm' ORDER BY k.updated_at DESC LIMIT 1;
    IF v_payload IS NULL OR jsonb_typeof(v_payload->'body'->'definitions') IS DISTINCT FROM 'array' THEN v_missing := v_missing || v_art; CONTINUE; END IF;
    SELECT coalesce(array_agg(DISTINCT lower(f #>> '{}')), '{}') INTO v_forms
    FROM jsonb_path_query(v_payload, 'lax $.lemmas[*].paradigm_info[*].inflection[*].word_form') f
    WHERE nullif(btrim(f #>> '{}'),'') IS NOT NULL;

    -- D10 30.10.2026 (agreed after review): items with their place in the article (sense path)
    FOR v_pos IN SELECT * FROM public.d10_ordbokene_explanation_paths_v1(v_payload) LOOP
      v_expl := v_pos.txt;
      -- single words; 2-3 words only when the expression is in the catalog
      SELECT coalesce(array_agg(t.term ORDER BY t.ord), '{}') INTO v_terms
      FROM public.d10_synonym_bm_terms_v1(v_expl, l.lemma, v_forms) t
      WHERE t.term !~ ' ' OR EXISTS (SELECT 1 FROM public.expression_catalog x WHERE x.normalized_key = t.term);
      CONTINUE WHEN coalesce(array_length(v_terms, 1), 0) = 0;
      -- "kvass / hvass", "høy / høg": the second spelling too when it has its own card
      -- (no new card for a spelling variant: it may belong to the same article)
      SELECT v_terms || coalesce(array_agg(DISTINCT v.w), '{}') INTO v_terms
      FROM (SELECT lower(btrim(split_part(p.part, ' / ', 2))) AS w
            FROM regexp_split_to_table(v_expl, '\\s*[,;]\\s*') p(part) WHERE p.part ~ ' / ') v
      WHERE v.w <> '' AND v.w <> lower(btrim(l.lemma)) AND NOT (v.w = ANY (v_terms))
        AND EXISTS (SELECT 1 FROM public.lexemes x WHERE lower(btrim(x.lemma)) = v.w AND x.pos = l.pos);

      INSERT INTO public.synonym_bm_gloss_v1 AS g (lexeme_id, article_id, gloss_text, terms, sense_path, def_ord)
      VALUES (p_lexeme_id, v_art, v_expl, v_terms, v_pos.sense_path, v_pos.def_ord)
      ON CONFLICT (article_id, gloss_text) DO UPDATE SET terms = EXCLUDED.terms, sense_path = EXCLUDED.sense_path,
        def_ord = EXCLUDED.def_ord, updated_at = now()
      RETURNING g.id INTO v_gloss;
      v_glosses := v_glosses + 1;

      INSERT INTO public.synonym_candidate_queue AS c (
        last_seen_collection, bm_gloss_id, pipeline_version, source_entity_type, source_entity_id,
        source_sense_anchor, naob_slug, naob_gloss, context_label,
        target_text, target_kind, expected_pos, origin_depth, stage1_status,
        synonym_group_key, root_synonym_lemma, source_job_id, dispatch_status, verification_evidence)
      SELECT v_run, v_gloss, v_version, 'lexeme', p_lexeme_id,
        'bm:' || v_art || ':' || left(md5(v_expl), 12), 'bm:' || v_art, v_expl, NULL,
        t.term, CASE WHEN t.term ~ ' ' THEN 'expression' ELSE 'lexeme' END,
        CASE WHEN t.term ~ ' ' THEN NULL ELSE l.pos END, p_depth,
        CASE WHEN t.term ~ ' ' THEN 'awaiting_target_resolution' ELSE 'candidate' END,
        'bm:' || v_art || '#' || left(md5(v_expl), 12), l.lemma, p_job_id,
        CASE WHEN p_depth > 0 THEN 'deferred_depth' ELSE 'pending' END,
        jsonb_build_object('collected_by', 'd10_synonym_bm_collect_lexeme_v1', 'source', 'bokmaalsordboka',
          'article_id', v_art, 'gloss_part', t.ord)
      FROM unnest(v_terms) WITH ORDINALITY t(term, ord)
      ON CONFLICT (bm_gloss_id, lower(btrim(target_text)), pipeline_version) WHERE bm_gloss_id IS NOT NULL
      DO UPDATE SET source_active=true,last_seen_collection=EXCLUDED.last_seen_collection,
       naob_gloss=EXCLUDED.naob_gloss,context_label=EXCLUDED.context_label,expected_pos=EXCLUDED.expected_pos,
       source_job_id=EXCLUDED.source_job_id,origin_depth=least(c.origin_depth,EXCLUDED.origin_depth),
       dispatch_status=CASE WHEN NOT c.source_active OR (c.dispatch_status='deferred_depth' AND EXCLUDED.origin_depth=0)
         THEN EXCLUDED.dispatch_status ELSE c.dispatch_status END,updated_at=now();
      GET DIAGNOSTICS v_n = ROW_COUNT;
      v_cands := v_cands + v_n;
    END LOOP;
  END LOOP;

  INSERT INTO public.synonym_bm_word_v1 AS w (lexeme_id, status, missing_articles, glosses, candidates, attempts, processed_at)
  VALUES (p_lexeme_id,
    CASE WHEN cardinality(v_missing) > 0 THEN 'waiting_article'
         WHEN cardinality(v_arts) = 0 THEN 'no_article' ELSE 'done' END,
    v_missing, v_glosses, v_cands, 1, now())
  ON CONFLICT (lexeme_id) DO UPDATE SET status = EXCLUDED.status, missing_articles = EXCLUDED.missing_articles,
    glosses = greatest(w.glosses, EXCLUDED.glosses), candidates = w.candidates + EXCLUDED.candidates,
    attempts = w.attempts + 1, processed_at = now();

  IF cardinality(v_missing)=0 AND cardinality(v_arts)>0 THEN
    UPDATE public.synonym_candidate_queue SET source_active=false,updated_at=now()
    WHERE source_entity_type='lexeme' AND source_entity_id=p_lexeme_id AND bm_gloss_id IS NOT NULL
      AND coalesce(source_sense_anchor,'') NOT LIKE 'sib:%' AND pipeline_version=v_version
      AND last_seen_collection IS DISTINCT FROM v_run AND source_active;
  END IF;
  INSERT INTO private.synonym_collection_state_v1(entity_type,entity_id,job_id,status,reason)
  VALUES('lexeme',p_lexeme_id,p_job_id,
    CASE WHEN cardinality(v_missing)>0 THEN 'waiting' WHEN cardinality(v_arts)=0 THEN 'error' ELSE 'complete' END,
    CASE WHEN cardinality(v_missing)>0 THEN 'article_missing' WHEN cardinality(v_arts)=0 THEN 'no_article'
         WHEN v_cands=0 THEN 'no_candidates_in_source' ELSE 'candidates_collected' END)
  ON CONFLICT(entity_type,entity_id) DO UPDATE SET job_id=EXCLUDED.job_id,status=EXCLUDED.status,
    reason=EXCLUDED.reason,checked_at=now();
  RETURN jsonb_build_object('ok', true, 'articles', cardinality(v_arts), 'missing', to_jsonb(v_missing),
    'glosses', v_glosses, 'candidates', v_cands);
END
$function$
