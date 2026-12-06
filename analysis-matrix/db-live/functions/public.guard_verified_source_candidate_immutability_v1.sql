-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.guard_verified_source_candidate_immutability_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
AS $function$
begin
  if old.status in ('verified','source_verified') and (
    new.source_id is distinct from old.source_id or new.topic_id is distinct from old.topic_id or
    new.source_section is distinct from old.source_section or new.source_pdf_page_from is distinct from old.source_pdf_page_from or
    new.source_pdf_page_to is distinct from old.source_pdf_page_to or new.source_printed_page_from is distinct from old.source_printed_page_from or
    new.source_printed_page_to is distinct from old.source_printed_page_to or new.knowledge_type is distinct from old.knowledge_type or
    new.title is distinct from old.title or new.statement is distinct from old.statement or new.source_excerpt is distinct from old.source_excerpt or
    new.extracted_payload is distinct from old.extracted_payload or new.digital_model is distinct from old.digital_model or
    new.execution_contract is distinct from old.execution_contract
  ) then raise exception 'verified/source_verified grammar source is immutable; create a new source candidate/version instead of editing candidate %', old.id; end if;
  return new;
end;$function$
