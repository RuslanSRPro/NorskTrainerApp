-- 20261115170000_d10_naob_gloss_prune_empty_v1  (C-1115-09, 15.11.2026)
-- Stale NAOB glosses of an article that has NO expressions were never removed: the extractor pruned only when it
-- extracted at least one row, and d10_naob_glosses_prune_v1 rejects an empty list (guard against parser failures).
-- Found on gå_1: today's page (46 425 chars, a small dialect article) has no expression markers, yet 235 glosses
-- written on 10.11.2026 are still active (the same expressions as gå_2).
-- New d10_naob_glosses_prune_v2: same as v1 (backup, synonym candidates removed with the gloss, rows held by a foreign
-- key only marked stale); an empty list is accepted only with p_empty_article_verified = true, which
-- naob-synonym-extractor sends after checking the page is the article of this headword. v1 is unchanged.

CREATE OR REPLACE FUNCTION public.d10_naob_glosses_prune_v2(p_slug text, p_keep jsonb,
  p_empty_article_verified boolean DEFAULT false)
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

  RETURN jsonb_build_object('ok', true, 'slug', p_slug, 'empty_article', jsonb_array_length(p_keep) = 0,
    'deleted', v_deleted,
    'synonym_candidates_deleted', v_candidates, 'kept_referenced', v_kept);
END;
$function$;

REVOKE ALL ON FUNCTION public.d10_naob_glosses_prune_v2(text, jsonb, boolean) FROM PUBLIC, anon, authenticated;
