-- live definition (pg_get_functiondef), overloads: 1

-- args: p_dry_run boolean
CREATE OR REPLACE FUNCTION public.d10_card_identity_backfill_v1(p_dry_run boolean DEFAULT true)
 RETURNS TABLE(action text, rule text, hidden_lemma text, hidden_pos text, hidden_id uuid, main_lemma text, main_pos text, main_id uuid, detail text)
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  SELECT * FROM public.d10_card_identity_sweep_v1(
    (SELECT coalesce(array_agg(l.id), '{}') FROM public.lexemes l
     WHERE coalesce(l.dictionary_status, 'active') <> 'excluded' AND coalesce(l.homograph_key, '') = ''),
    NULL, p_dry_run)
$function$
