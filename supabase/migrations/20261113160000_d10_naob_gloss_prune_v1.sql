-- 20261113160000_d10_naob_gloss_prune_v1.sql
-- D10 13.11.2026, C-1113-12 (вопрос 3, Аудит = полная перезапись; M011).
-- naob-synonym-extractor только добавлял / обновлял глоссы (upsert по normalized_key, naob_slug, anchor_id, gloss_index)
-- и никогда не убирал те, которых на странице больше нет. После перенумерации статей NAOB (hete: «hete opp» был под
-- hete_3, сейчас hete_3 = «называться») старые глоссы оставались под старым слагом, и привязка семейства по слагам
-- уводила выражение не к той карточке.
-- Теперь: когда страница разобрана заново в этом анализе (naob-family-expressions-worker передаёт prune_stale при
-- fresh_since), глоссы этого слага, которых нет в новом разборе, удаляются (копия — в бэкап). Строки, на которые
-- ссылается очередь синонимов (synonym_candidate_queue.gloss_id, ON DELETE RESTRICT) или другой внешний ключ,
-- остаются и возвращаются списком kept_referenced.
-- Пара: naob-synonym-extractor (prune_stale), naob-family-expressions-worker (prune_stale при fresh_since).

CREATE TABLE IF NOT EXISTS private.d10_naob_gloss_prune_backup_v1 (
  id bigserial PRIMARY KEY,
  naob_slug text NOT NULL,
  row_data jsonb NOT NULL,
  pruned_at timestamptz NOT NULL DEFAULT now()
);
REVOKE ALL ON private.d10_naob_gloss_prune_backup_v1 FROM PUBLIC;

CREATE OR REPLACE FUNCTION public.d10_naob_glosses_prune_v1(p_slug text, p_keep jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  r public.naob_expression_glosses;
  v_deleted integer := 0;
  v_kept jsonb := '[]'::jsonb;
BEGIN
  -- an empty new extraction never prunes (a parser failure must not wipe a page)
  IF p_slug IS NULL OR btrim(p_slug) = '' OR p_keep IS NULL OR jsonb_typeof(p_keep) <> 'array'
     OR jsonb_array_length(p_keep) = 0 THEN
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
    IF EXISTS (SELECT 1 FROM public.synonym_candidate_queue q WHERE q.gloss_id = r.id) THEN
      v_kept := v_kept || jsonb_build_object('expression', r.expression_lemma, 'gloss_type', r.gloss_type,
        'reason', 'synonym_candidate_queue');
      CONTINUE;
    END IF;
    BEGIN
      DELETE FROM public.naob_expression_glosses WHERE id = r.id;
      INSERT INTO private.d10_naob_gloss_prune_backup_v1 (naob_slug, row_data) VALUES (p_slug, to_jsonb(r));
      v_deleted := v_deleted + 1;
    EXCEPTION WHEN foreign_key_violation THEN
      v_kept := v_kept || jsonb_build_object('expression', r.expression_lemma, 'gloss_type', r.gloss_type,
        'reason', 'foreign_key');
    END;
  END LOOP;

  RETURN jsonb_build_object('ok', true, 'slug', p_slug, 'deleted', v_deleted, 'kept_referenced', v_kept);
END;
$function$;

REVOKE ALL ON FUNCTION public.d10_naob_glosses_prune_v1(text, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_naob_glosses_prune_v1(text, jsonb) TO service_role;
