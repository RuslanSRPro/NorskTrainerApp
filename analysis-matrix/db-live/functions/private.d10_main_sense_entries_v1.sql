-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_id uuid
CREATE OR REPLACE FUNCTION private.d10_main_sense_entries_v1(p_lexeme_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  WITH pin AS (
    SELECT m.homograph FROM private.d10_card_main_sense_v1 m WHERE m.lexeme_id = p_lexeme_id AND m.source = 'lexin'
  ), rows AS (
    SELECT t.source_entry_id::text AS entry_id, t.entry_order, t.sense_rank, t.translation_rank, t.id,
      t.language_code, t.source_homograph,
      coalesce(nullif(btrim(t.canonical_translation), ''), t.translation) AS tr
    FROM public.entity_translations t
    WHERE t.lexeme_id = p_lexeme_id AND t.expression_id IS NULL AND t.source = 'lexin'
      AND t.translation_type = 'primary' AND t.language_code IN ('uk', 'en') AND t.source_entry_id IS NOT NULL
      AND nullif(btrim(t.translation), '') IS NOT NULL
      AND NOT (t.source_homograph IS NOT NULL AND (SELECT homograph FROM pin) IS NOT NULL
               AND t.source_homograph <> (SELECT homograph FROM pin))
  ), entries AS (
    SELECT r.entry_id, min(r.entry_order) AS entry_order,
      (array_agg(r.tr ORDER BY r.sense_rank NULLS LAST, r.translation_rank NULLS LAST, r.id)
         FILTER (WHERE r.language_code = 'uk'))[1:3] AS uk,
      (array_agg(r.tr ORDER BY r.sense_rank NULLS LAST, r.translation_rank NULLS LAST, r.id)
         FILTER (WHERE r.language_code = 'en'))[1:2] AS en
    FROM rows r GROUP BY r.entry_id
  )
  SELECT coalesce(jsonb_agg(jsonb_build_object('id', e.entry_id, 'uk', to_jsonb(e.uk), 'en', coalesce(to_jsonb(e.en), '[]'::jsonb),
      'definition', (SELECT left(string_agg(d.definition, ' / ' ORDER BY d.definition), 300) FROM public.entity_definitions d
                     WHERE d.lexeme_id = p_lexeme_id AND d.expression_id IS NULL AND d.source = 'lexin'
                       AND d.language_code = 'nb' AND d.source_entry_id::text = e.entry_id))
    ORDER BY e.entry_order NULLS LAST, e.entry_id), '[]'::jsonb)
  FROM entries e WHERE e.uk IS NOT NULL AND cardinality(e.uk) > 0
$function$
