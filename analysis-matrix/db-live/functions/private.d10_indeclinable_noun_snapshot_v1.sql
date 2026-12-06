-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_id uuid
CREATE OR REPLACE FUNCTION private.d10_indeclinable_noun_snapshot_v1(p_lexeme_id uuid)
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  SELECT ms.id
  FROM public.lexemes l
  JOIN private.authoritative_morphology_snapshots_v2 ms
    ON ms.lexeme_id = l.id AND ms.requested_pos = 'noun'
  WHERE l.id = p_lexeme_id AND l.pos = 'noun'
    AND ms.state = 'ready' AND ms.is_complete AND ms.is_active
    AND ms.finalized_at IS NOT NULL AND ms.superseded_at IS NULL
    AND ms.normalized_query = lower(btrim(l.lemma))
    AND 'bm' = ANY(ms.dictionaries)
    AND EXISTS (SELECT 1 FROM public.lexeme_form_display_v2 f
                WHERE f.snapshot_id = ms.id AND f.lexeme_id = l.id
                  AND f.dictionary_code = 'bm' AND f.form_key = 'noun_unmarked'
                  AND 'ordbokene:official-form' = ANY(f.evidence_ids))
    AND NOT EXISTS (SELECT 1 FROM public.lexeme_form_display_v2 f
                    WHERE f.snapshot_id = ms.id AND f.lexeme_id = l.id
                      AND f.dictionary_code = 'bm' AND f.form_key <> 'noun_unmarked')
  LIMIT 1;
$function$
