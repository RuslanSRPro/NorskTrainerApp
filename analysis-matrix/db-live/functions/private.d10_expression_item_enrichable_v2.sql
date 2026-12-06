-- live definition (pg_get_functiondef), overloads: 1

-- args: i lexeme_processing_items
CREATE OR REPLACE FUNCTION private.d10_expression_item_enrichable_v2(i lexeme_processing_items)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  SELECT i.current_stage = 'semantic_audit' OR (
    i.current_stage = 'admission_gate' AND (
      EXISTS (SELECT 1 FROM private.d10_job_family_injections_v1 f
              WHERE f.job_id=i.job_id AND f.expression_id=i.expression_id AND f.item_id=i.id)
      OR (
        i.status='done' AND i.result_summary->>'admission_status'='weak_evidence_only'
        AND i.result_summary->>'card_check_incomplete'='false'
        AND EXISTS (
          SELECT 1 FROM public.expression_catalog e
          JOIN public.lexemes l ON l.id=e.lexeme_id
          WHERE e.id=i.expression_id AND l.dictionary_status='active'
        )
      )
    )
  );
$function$
