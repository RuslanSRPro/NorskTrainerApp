-- live definition (pg_get_functiondef), overloads: 1

-- args: p_slug text, p_keep jsonb, p_empty_article_verified boolean
CREATE OR REPLACE FUNCTION public.d10_naob_glosses_prune_v2(p_slug text, p_keep jsonb, p_empty_article_verified boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  r public.naob_expression_glosses;
  v_deleted integer := 0;
  v_candidates integer := 0;
  v_n integer;
  v_kept jsonb := '[]'::jsonb;
  v_links jsonb := '[]'::jsonb;   -- C-1115-12: synonym links whose pairs go with the removed glosses
  v_relink jsonb;
BEGIN
  -- an empty new extraction never prunes (a parser failure must not wipe a page) ...
  -- C-1115-09: ... unless the caller verified that it parsed the right article (article page of this headword,
  -- fresh within the analysis) and that article simply has no expressions: then all old rows of the slug are stale
  IF p_slug IS NULL OR btrim(p_slug) = '' OR p_keep IS NULL OR jsonb_typeof(p_keep) <> 'array'
     OR (jsonb_array_length(p_keep) = 0 AND p_empty_article_verified IS NOT TRUE) THEN
    RAISE EXCEPTION 'INVALID_GLOSS_PRUNE';
  END IF;

  FOR r IN
    SELECT g.* FROM public.naob_expression_glosses g
    WHERE g.naob_slug = p_slug
      AND NOT EXISTS (
        SELECT 1 FROM jsonb_array_elements(p_keep) k
        WHERE k->>'normalized_key' = g.normalized_key
          AND (k->>'anchor_id') IS NOT DISTINCT FROM g.anchor_id::text
          AND (k->>'gloss_index') IS NOT DISTINCT FROM g.gloss_index::text)
  LOOP
    BEGIN
      -- C-1113-16: synonym candidates built on a gloss the page no longer has are removed with it (copies saved;
      -- synonym_pair_v1 / synonym_refresh_queue_v1 go by ON DELETE CASCADE, their rows are saved too); the synonym
      -- collection of the job builds the candidates again from the fresh glosses.
      INSERT INTO private.d10_naob_gloss_prune_backup_v1 (naob_slug, row_data)
      SELECT p_slug, jsonb_build_object('table', 'synonym_pair_v1', 'row', to_jsonb(sp))
      FROM public.synonym_pair_v1 sp
      WHERE sp.candidate_id IN (SELECT q.id FROM public.synonym_candidate_queue q WHERE q.gloss_id = r.id);
      INSERT INTO private.d10_naob_gloss_prune_backup_v1 (naob_slug, row_data)
      SELECT p_slug, jsonb_build_object('table', 'synonym_candidate_queue', 'row', to_jsonb(q))
      FROM public.synonym_candidate_queue q WHERE q.gloss_id = r.id;
      -- C-1115-12: the links (both entities) of the pairs that go away, to re-check their publication afterwards
      v_links := v_links || coalesce((
        SELECT jsonb_agg(DISTINCT jsonb_build_object('st', sp.source_entity_type, 'si', sp.source_entity_id,
                                                     'tt', sp.target_entity_type, 'ti', sp.target_entity_id))
        FROM public.synonym_pair_v1 sp
        WHERE sp.candidate_id IN (SELECT q.id FROM public.synonym_candidate_queue q WHERE q.gloss_id = r.id)), '[]'::jsonb);
      DELETE FROM public.synonym_candidate_queue q WHERE q.gloss_id = r.id;
      GET DIAGNOSTICS v_n = ROW_COUNT;
      DELETE FROM public.naob_expression_glosses WHERE id = r.id;
      v_candidates := v_candidates + v_n;  -- counted only when the gloss itself is gone (else rolled back)
      INSERT INTO private.d10_naob_gloss_prune_backup_v1 (naob_slug, row_data) VALUES (p_slug, to_jsonb(r));
      v_deleted := v_deleted + 1;
    EXCEPTION WHEN foreign_key_violation THEN
      UPDATE public.naob_expression_glosses SET stale_at = coalesce(stale_at, now()) WHERE id = r.id;
      v_kept := v_kept || jsonb_build_object('expression', r.expression_lemma, 'gloss_type', r.gloss_type,
        'reason', 'foreign_key');
    END;
  END LOOP;

  -- C-1113-15: rows found again on the fresh page are current (a stale mark from an earlier pass is removed)
  UPDATE public.naob_expression_glosses g SET stale_at = NULL
  WHERE g.naob_slug = p_slug AND g.stale_at IS NOT NULL
    AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(p_keep) k
      WHERE k->>'normalized_key' = g.normalized_key
        AND (k->>'anchor_id') IS NOT DISTINCT FROM g.anchor_id::text
        AND (k->>'gloss_index') IS NOT DISTINCT FROM g.gloss_index::text);

  -- C-1115-12: a published synonym link is re-checked from the pairs that are left (kept on other pairs, or withdrawn);
  -- the synonyms of the cards are synced. A failure here never undoes the cleanup itself.
  BEGIN
    v_relink := private.d10_synonym_relink_v1(v_links);
  EXCEPTION WHEN others THEN
    v_relink := jsonb_build_object('error', SQLERRM);
  END;

  RETURN jsonb_build_object('ok', true, 'slug', p_slug, 'links_rechecked', v_relink, 'empty_article', jsonb_array_length(p_keep) = 0,
    'deleted', v_deleted,
    'synonym_candidates_deleted', v_candidates, 'kept_referenced', v_kept);
END;
$function$
