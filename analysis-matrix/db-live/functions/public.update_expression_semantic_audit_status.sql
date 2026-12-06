-- live definition (pg_get_functiondef), overloads: 1

-- args: p_id uuid, p_status text, p_quality text, p_semantic_confidence text, p_review_status text, p_conflicts jsonb, p_audit_notes jsonb, p_source text, p_evidence jsonb, p_verification_confidence text, p_source_confidence text, p_form_confidence text, p_learning_confidence text
CREATE OR REPLACE FUNCTION public.update_expression_semantic_audit_status(p_id uuid, p_status text, p_quality text, p_semantic_confidence text, p_review_status text, p_conflicts jsonb, p_audit_notes jsonb, p_source text, p_evidence jsonb, p_verification_confidence text DEFAULT NULL::text, p_source_confidence text DEFAULT NULL::text, p_form_confidence text DEFAULT NULL::text, p_learning_confidence text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
begin
  update public.expression_semantic_enrichment
  set
    status = p_status,
    quality = p_quality,
    semantic_confidence = p_semantic_confidence,
    verification_confidence = p_verification_confidence,
    source_confidence = p_source_confidence,
    form_confidence = p_form_confidence,
    learning_confidence = p_learning_confidence,
    review_status = p_review_status,
    conflicts = coalesce(p_conflicts, '[]'::jsonb),
    audit_notes = coalesce(p_audit_notes, '[]'::jsonb),
    source = p_source,
    evidence = coalesce(p_evidence, '{}'::jsonb),
    updated_at = now()
  where id = p_id;
end;
$function$
