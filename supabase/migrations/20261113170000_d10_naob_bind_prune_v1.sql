-- 20261113170000_d10_naob_bind_prune_v1.sql
-- D10 13.11.2026, C-1113-13 (вопрос 3, Аудит = полная перезапись; M010).
-- d10_naob_family_bind_v1 только добавлял / обновлял привязки семейства NAOB (ON CONFLICT DO UPDATE) и никогда не
-- снимал те, которые новый прогон не подтвердил. hete: «hete opp» (NAOB hete_2, «греть», hete II) остался привязан к
-- «называться» (f16477a7) по старой нумерации hete_3, у hete II — 0 привязок; brenne (только Ordbøkene, по статье) — верно.
-- Теперь d10_naob_family_bind_v2(root, slugs, prune): вызывает v1 (та же логика привязки), затем при prune снимает
-- привязки ЭТОЙ карточки с source_kind = 'naob_parent_article', которые этот вызов не подтвердил (updated_at раньше
-- начала вызова; v1 ставит clock_timestamp() и при вставке, и при обновлении). Привязки Ordbøkene и других источников
-- не трогаются. Снятые строки — в private.d10_naob_bind_prune_backup_v1. Пустые slugs + prune (у NAOB нет статей этой
-- карточки по свежим данным) снимают все NAOB-привязки карточки.
-- prune ставит naob-family-expressions-worker только в Аудите (fresh_since). Пара: naob-family-expressions-worker.

CREATE TABLE IF NOT EXISTS private.d10_naob_bind_prune_backup_v1 (
  id bigserial PRIMARY KEY,
  root_lexeme_id uuid NOT NULL,
  row_data jsonb NOT NULL,
  pruned_at timestamptz NOT NULL DEFAULT now()
);
REVOKE ALL ON private.d10_naob_bind_prune_backup_v1 FROM PUBLIC;

CREATE OR REPLACE FUNCTION public.d10_naob_family_bind_v2(p_root_lexeme_id uuid, p_slugs text[], p_prune boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_start timestamptz := clock_timestamp();
  v_res jsonb;
  v_n integer := 0;
  v_removed jsonb := '[]'::jsonb;
BEGIN
  v_res := public.d10_naob_family_bind_v1(p_root_lexeme_id, p_slugs);
  IF NOT coalesce(p_prune, false) THEN
    RETURN v_res;
  END IF;

  WITH gone AS (
    DELETE FROM private.lexeme360_expression_roots_v1 b
    WHERE b.root_lexeme_id = p_root_lexeme_id
      AND b.source_kind = 'naob_parent_article'
      AND b.updated_at < v_start
    RETURNING b.*
  ), saved AS (
    INSERT INTO private.d10_naob_bind_prune_backup_v1 (root_lexeme_id, row_data)
    SELECT g.root_lexeme_id, to_jsonb(g) FROM gone g
    RETURNING 1
  )
  SELECT count(*), coalesce(jsonb_agg(coalesce(e.lemma, g.expression_id::text) ORDER BY e.lemma), '[]'::jsonb)
  INTO v_n, v_removed
  FROM gone g
  LEFT JOIN public.expression_catalog e ON e.id = g.expression_id;

  RETURN v_res || jsonb_build_object('pruned', v_n, 'pruned_expressions', v_removed);
END;
$function$;

REVOKE ALL ON FUNCTION public.d10_naob_family_bind_v2(uuid, text[], boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_naob_family_bind_v2(uuid, text[], boolean) TO service_role;
