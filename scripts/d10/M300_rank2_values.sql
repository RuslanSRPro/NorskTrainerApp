-- Synthetic values only. expected = should delete the row.
WITH inputs(label,lang,rk,review,src,langs,payload,expected) AS (VALUES
 ('go-over-uk2','uk',2,'accepted','ai_fallback','uk','[{"translation_rank":1}]',false),
 ('keep-en2','en',2,'accepted','ai_fallback','en','[{"translation_rank":1}]',false),
 ('replace-main','uk',1,'accepted','ai_fallback','uk','[{"translation_rank":1}]',true),
 ('lexin','en',1,null,'lexin','en','[{}]',false),
 ('manual','uk',1,null,'manual_verified','uk','[{}]',false),
 ('other-language','en',2,'accepted','ai_fallback','uk','[{}]',false),
 ('full-pair','uk',2,'accepted','ai_fallback','uk,en','[{},{}]',true),
 ('two-ranks','en',2,'accepted','ai_fallback','en','[{"translation_rank":1},{"translation_rank":2}]',true),
 ('unverified','uk',2,null,'ai_fallback','uk','[{}]',true),
 ('rejected','uk',2,'rejected','ai_fallback','uk','[{}]',true),
 ('implicit-first','en',2,'accepted','ai_fallback','en','[{}]',false)
), cases AS (
 SELECT label,lang AS language_code,rk AS translation_rank,src AS source,
 jsonb_build_object('review',jsonb_build_object('status',review)) AS enrichment_evidence,
 string_to_array(langs,',') AS v_langs,payload::jsonb AS p_rows,payload::jsonb AS p_translations,
 1 AS lexeme_id,1 AS p_lexeme_id,NULL::integer AS expression_id,NULL::integer AS p_expression_id,
 'primary'::text AS translation_type,expected FROM inputs
), checks AS (
SELECT 'd10_publish_expression_enrichment_v5' AS path, 'before' AS stage, label, expected, (expression_id = p_expression_id AND source = 'ai_fallback'
    AND language_code = ANY (v_langs) AND translation_type IN ('primary', 'expression_primary')) IS TRUE AS would_delete FROM (SELECT label,language_code,translation_rank,source,enrichment_evidence,v_langs,p_rows,p_translations,lexeme_id,p_lexeme_id,1 AS expression_id,1 AS p_expression_id,'expression_primary'::text AS translation_type,expected FROM cases) t
UNION ALL
SELECT 'd10_publish_expression_enrichment_v5' AS path, 'after' AS stage, label, expected, (expression_id = p_expression_id AND source = 'ai_fallback'
    AND language_code = ANY (v_langs) AND translation_type IN ('primary', 'expression_primary')
    AND NOT (
      jsonb_array_length(p_translations) = 1
      AND coalesce((p_translations -> 0 ->> 'translation_rank')::integer, 1) = 1
      AND translation_rank IS NOT DISTINCT FROM 2
      AND (enrichment_evidence #>> '{review,status}') IS NOT DISTINCT FROM 'accepted'
    )) IS TRUE AS would_delete FROM (SELECT label,language_code,translation_rank,source,enrichment_evidence,v_langs,p_rows,p_translations,lexeme_id,p_lexeme_id,1 AS expression_id,1 AS p_expression_id,'expression_primary'::text AS translation_type,expected FROM cases) t
UNION ALL
SELECT 'd10_publish_word_translations_v1' AS path, 'before' AS stage, label, expected, (t.lexeme_id = p_lexeme_id AND t.expression_id IS NULL AND t.source = 'ai_fallback'
    AND t.translation_type IN ('primary', 'expression_primary') AND t.language_code = ANY (v_langs)) IS TRUE AS would_delete FROM cases t
UNION ALL
SELECT 'd10_publish_word_translations_v1' AS path, 'after' AS stage, label, expected, (t.lexeme_id = p_lexeme_id AND t.expression_id IS NULL AND t.source = 'ai_fallback'
    AND t.translation_type IN ('primary', 'expression_primary') AND t.language_code = ANY (v_langs)
    AND NOT (
      jsonb_array_length(p_rows) = 1
      AND coalesce((p_rows -> 0 ->> 'translation_rank')::integer, 1) = 1
      AND t.translation_rank IS NOT DISTINCT FROM 2
      AND (t.enrichment_evidence #>> '{review,status}') IS NOT DISTINCT FROM 'accepted'
    )) IS TRUE AS would_delete FROM cases t
)
SELECT path,stage,count(*) AS tested, count(*) FILTER (WHERE expected=would_delete) AS passed,
 array_agg(label) FILTER (WHERE expected<>would_delete) AS failures
FROM checks GROUP BY path,stage ORDER BY path,stage;
