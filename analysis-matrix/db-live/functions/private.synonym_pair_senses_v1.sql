-- live definition (pg_get_functiondef), overloads: 1

-- args: p_snapshot jsonb, p_s_type text, p_s_id uuid, p_t_type text, p_t_id uuid, p_t_article text, p_matched_text text
CREATE OR REPLACE FUNCTION private.synonym_pair_senses_v1(p_snapshot jsonb, p_s_type text, p_s_id uuid, p_t_type text, p_t_id uuid, p_t_article text, p_matched_text text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  WITH s AS (
    SELECT coalesce(nullif(btrim(p_snapshot->'source'->'sense_context'->>'focus_gloss'), ''),
                    nullif(btrim(p_snapshot->'source'->>'definition_nb'), '')) AS txt,
           CASE WHEN (p_snapshot->'source'->'sense_context'->>'article_id') ~ '^[0-9]+$'
                  THEN (p_snapshot->'source'->'sense_context'->>'article_id')::bigint
                WHEN (p_snapshot->'source'->>'naob_slug') ~ '^bm:[0-9]+$'
                  THEN substring(p_snapshot->'source'->>'naob_slug' from '^bm:([0-9]+)$')::bigint END AS art,
           nullif(btrim(p_snapshot->'source'->>'context_label'), '') AS ctx,
           nullif(btrim(p_matched_text), '') AS ttxt,
           CASE WHEN p_t_article ~ '^[0-9]+$' THEN p_t_article::bigint
                WHEN (p_snapshot->'target'->>'article_id') ~ '^[0-9]+$' THEN (p_snapshot->'target'->>'article_id')::bigint END AS tart
  )
  SELECT jsonb_build_object(
    'source_sense_key', private.synonym_sense_key_v1(p_s_type, p_s_id, s.art, s.txt, s.ctx),
    'target_sense_key', private.synonym_sense_key_v1(p_t_type, p_t_id, s.tart, s.ttxt, NULL),
    'source_sense_text', s.txt, 'source_article', s.art, 'source_context', s.ctx,
    'target_sense_text', s.ttxt, 'target_article', s.tart)
  FROM s;
$function$
