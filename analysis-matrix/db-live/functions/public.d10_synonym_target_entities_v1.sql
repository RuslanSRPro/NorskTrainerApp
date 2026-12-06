-- live definition (pg_get_functiondef), overloads: 1

-- args: p_target text, p_kind text
CREATE OR REPLACE FUNCTION public.d10_synonym_target_entities_v1(p_target text, p_kind text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  SELECT coalesce(jsonb_agg(e ORDER BY e->>'pos', e->>'homograph_key', e->>'id'), '[]'::jsonb) FROM (
    SELECT jsonb_build_object('entity_type', 'lexeme', 'id', l.id, 'pos', l.pos,
      'homograph_key', coalesce(l.homograph_key, ''), 'verification_status', l.verification_status,
      'dictionary_status', l.dictionary_status) AS e
    FROM public.lexemes l
    WHERE p_kind = 'lexeme' AND lower(btrim(l.lemma)) = p_target AND coalesce(l.pos, '') <> 'expression'
    UNION ALL
    SELECT jsonb_build_object('entity_type', 'expression', 'id', x.id, 'pos', 'expression',
      'verification_status', x.verification_status, 'lexeme_id', x.lexeme_id)
    FROM public.expression_catalog x
    WHERE p_kind = 'expression' AND x.normalized_key = p_target
  ) q;
$function$
