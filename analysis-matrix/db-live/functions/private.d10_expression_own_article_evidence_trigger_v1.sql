-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION private.d10_expression_own_article_evidence_trigger_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
BEGIN
  -- Never break the source-check write of lexical-worker: an error here is
  -- logged and the evidence can be recorded later (backfill block below).
  BEGIN
    PERFORM public.d10_record_expression_own_article_evidence_v1(NEW.id);
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'd10_expression_own_article_evidence: check % skipped: %', NEW.id, SQLERRM;
  END;
  RETURN NULL;
END;
$function$
