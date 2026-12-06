-- live definition (pg_get_functiondef), overloads: 1

-- args: p_id uuid, p_updated_at timestamp with time zone, p_lexeme_id uuid, p_reason text
CREATE OR REPLACE FUNCTION public.d10_mark_old_word_example_rejected_v1(p_id uuid, p_updated_at timestamp with time zone, p_lexeme_id uuid, p_reason text)
 RETURNS void
 LANGUAGE sql
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  UPDATE public.entity_examples
     SET enrichment_evidence = coalesce(enrichment_evidence, '{}'::jsonb) ||
         jsonb_build_object('old_example_rejection', jsonb_build_object('reason', p_reason, 'at', now())),
         updated_at = now()
   WHERE id = p_id AND updated_at = p_updated_at AND lexeme_id = p_lexeme_id
     AND expression_id IS NULL AND source = 'ai_fallback';
$function$
