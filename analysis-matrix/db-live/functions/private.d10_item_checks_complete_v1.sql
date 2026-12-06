-- live definition (pg_get_functiondef), overloads: 1

-- args: p_item_id uuid
CREATE OR REPLACE FUNCTION private.d10_item_checks_complete_v1(p_item_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  -- C-1113-21: every source answered for this item: the 5 checks exist and each ended done / partial, without an
  -- error answer (quality 'error') and without the Ordbøkene search fallback (lookup_fallback = search unavailable)
  SELECT count(DISTINCT sc.source) >= 5
     AND bool_and(sc.status IN ('done', 'partial')
                  AND coalesce(sc.quality, '') <> 'error'
                  AND coalesce(sc.evidence->>'lookup_fallback', '') = ''
                  -- C-1115-08: the adapter writes it in raw_preview (the line above never matched)
                  AND coalesce(sc.evidence->'raw_preview'->>'lookup_fallback', '') = ''
                  -- C-1115-07: an answer marked incomplete (NAOB article candidate not opened / not confirmed,
                  -- NAOB pages unavailable)
                  AND coalesce(sc.evidence->'raw_preview'->>'check_incomplete', '') = '')
  FROM public.lexeme_source_checks sc
  WHERE sc.item_id = p_item_id
    AND sc.source IN ('Ordbokene', 'NAOB', 'Lexin', 'Språkrådet', 'Wiktionary');
$function$
