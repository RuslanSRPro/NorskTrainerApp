BEGIN;
CREATE FUNCTION public.d10_mark_old_word_example_rejected_v1(
  p_id uuid, p_updated_at timestamptz, p_lexeme_id uuid, p_reason text
) RETURNS void LANGUAGE sql SECURITY INVOKER SET search_path TO pg_catalog, public AS $fn$
  UPDATE public.entity_examples
     SET enrichment_evidence = coalesce(enrichment_evidence, '{}'::jsonb) ||
         jsonb_build_object('old_example_rejection', jsonb_build_object('reason', p_reason, 'at', now())),
         updated_at = now()
   WHERE id = p_id AND updated_at = p_updated_at AND lexeme_id = p_lexeme_id
     AND expression_id IS NULL AND source = 'ai_fallback';
$fn$;
REVOKE ALL ON FUNCTION public.d10_mark_old_word_example_rejected_v1(uuid,timestamptz,uuid,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_mark_old_word_example_rejected_v1(uuid,timestamptz,uuid,text) TO service_role;
DO $patch$
DECLARE
  src text := pg_get_functiondef('private.d10_card_example_candidates_v1(uuid[])'::regprocedure);
  anchor text := 'WHERE e.language_code = ''nb'' AND e.example_text';
BEGIN
  IF array_length(string_to_array(src, anchor),1) <> 2 THEN
    RAISE EXCEPTION 'Unexpected card example selector';
  END IF;
  EXECUTE replace(src, anchor, 'WHERE NOT (coalesce(e.enrichment_evidence, ''{}''::jsonb) ? ''old_example_rejection'') AND e.language_code = ''nb'' AND e.example_text');
END;
$patch$;
COMMIT;
