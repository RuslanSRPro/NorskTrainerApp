-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.d10_synonym_publication_off_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE r record; v_n integer := 0;
BEGIN
  UPDATE public.synonym_verifier_config_v1 SET dry_run = true, updated_at = now() WHERE singleton;
  FOR r IN SELECT DISTINCT x.lid FROM (
      SELECT CASE WHEN a.source_entity_type = 'lexeme' THEN a.source_entity_id
                  ELSE (SELECT e.lexeme_id FROM public.expression_catalog e WHERE e.id = a.source_entity_id) END AS lid
      FROM public.authoritative_semantic_relations a WHERE a.relation_type = 'synonym') x WHERE x.lid IS NOT NULL
  LOOP
    PERFORM public.sync_lexeme_synonym_column(r.lid);
    v_n := v_n + 1;
  END LOOP;
  RETURN jsonb_build_object('ok', true, 'cards_synced', v_n);
END
$function$
