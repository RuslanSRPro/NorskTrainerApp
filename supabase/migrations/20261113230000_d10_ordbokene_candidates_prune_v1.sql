-- 20261113230000_d10_ordbokene_candidates_prune_v1.sql
-- D10 13.11.2026, C-1113-20 (вопрос 3, D17; M010 — часть Ordbøkene).
-- ordbokene-expression-extractor при разборе родительской статьи только добавлял / обновлял кандидатов-подстатей
-- (save_ordbokene_expression_candidate). Подстатья, которой в статье больше нет или которая перенумерована («siste
-- reise»: 126311 в кэше от 28.10, сейчас другой номер), оставалась кандидатом, её привязка 360 к корню — тоже.
-- Теперь d10_ordbokene_candidates_prune_v1(parent_article, dictionary, keep[]): после СВЕЖЕГО разбора (extractor с
-- prune_stale; ordbokene-lexeme-pipeline-worker ставит его только при force_refresh, т.е. в Аудите) удаляет кандидатов
-- этой родительской статьи, которых нет в новом разборе, и снимает их привязки (source_kind ordbokene_parent_article,
-- source_article_id = родительская статья), если то же выражение не подтверждено оставшимся кандидатом этой статьи.
-- Копии — private.d10_ordbokene_prune_backup_v1. Пустой разбор не чистит (keep пуст — ошибка).

CREATE TABLE IF NOT EXISTS private.d10_ordbokene_prune_backup_v1 (
  id bigserial PRIMARY KEY,
  parent_article_id bigint NOT NULL,
  kind text NOT NULL,
  row_data jsonb NOT NULL,
  pruned_at timestamptz NOT NULL DEFAULT now()
);
REVOKE ALL ON private.d10_ordbokene_prune_backup_v1 FROM PUBLIC;

CREATE OR REPLACE FUNCTION public.d10_ordbokene_candidates_prune_v1(p_parent_article_id bigint, p_dictionary_code text,
  p_keep bigint[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_dict text := lower(btrim(coalesce(p_dictionary_code, '')));
  v_candidates integer := 0;
  v_bindings integer := 0;
  v_removed jsonb := '[]'::jsonb;
BEGIN
  IF p_parent_article_id IS NULL OR p_parent_article_id <= 0 OR v_dict = ''
     OR coalesce(cardinality(p_keep), 0) = 0 THEN
    RAISE EXCEPTION 'INVALID_ORDBOKENE_PRUNE';
  END IF;

  CREATE TEMP TABLE IF NOT EXISTS d10_ob_prune_stale (id uuid, expression_id uuid, lemma text, candidate_article_id bigint)
    ON COMMIT DROP;
  TRUNCATE d10_ob_prune_stale;
  INSERT INTO d10_ob_prune_stale
  SELECT c.id, c.promoted_expression_id, c.lemma, c.candidate_article_id
  FROM public.ordbokene_expression_candidates c
  WHERE c.parent_article_id = p_parent_article_id
    AND lower(c.parent_dictionary_code) = v_dict
    AND NOT (c.candidate_article_id = ANY (p_keep));

  -- bindings of expressions that only the stale candidates carried for this parent article
  WITH gone AS (
    DELETE FROM private.lexeme360_expression_roots_v1 b
    WHERE b.source_kind = 'ordbokene_parent_article'
      AND b.source_article_id = p_parent_article_id
      AND b.expression_id IN (SELECT s.expression_id FROM d10_ob_prune_stale s WHERE s.expression_id IS NOT NULL)
      AND NOT EXISTS (
        SELECT 1 FROM public.ordbokene_expression_candidates k
        WHERE k.parent_article_id = p_parent_article_id AND lower(k.parent_dictionary_code) = v_dict
          AND k.candidate_article_id = ANY (p_keep) AND k.promoted_expression_id = b.expression_id)
    RETURNING b.*
  ), saved AS (
    INSERT INTO private.d10_ordbokene_prune_backup_v1 (parent_article_id, kind, row_data)
    SELECT p_parent_article_id, 'lexeme360_expression_roots_v1', to_jsonb(g) FROM gone g
    RETURNING 1
  )
  SELECT count(*) INTO v_bindings FROM saved;

  INSERT INTO private.d10_ordbokene_prune_backup_v1 (parent_article_id, kind, row_data)
  SELECT p_parent_article_id, 'ordbokene_expression_candidates', to_jsonb(c)
  FROM public.ordbokene_expression_candidates c WHERE c.id IN (SELECT s.id FROM d10_ob_prune_stale s);

  SELECT coalesce(jsonb_agg(jsonb_build_object('lemma', s.lemma, 'article', s.candidate_article_id) ORDER BY s.lemma),
    '[]'::jsonb) INTO v_removed FROM d10_ob_prune_stale s;

  DELETE FROM public.ordbokene_expression_candidates c WHERE c.id IN (SELECT s.id FROM d10_ob_prune_stale s);
  GET DIAGNOSTICS v_candidates = ROW_COUNT;

  RETURN jsonb_build_object('ok', true, 'parent_article_id', p_parent_article_id, 'candidates_deleted', v_candidates,
    'bindings_deleted', v_bindings, 'removed', v_removed);
END;
$function$;

REVOKE ALL ON FUNCTION public.d10_ordbokene_candidates_prune_v1(bigint, text, bigint[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_ordbokene_candidates_prune_v1(bigint, text, bigint[]) TO service_role;
