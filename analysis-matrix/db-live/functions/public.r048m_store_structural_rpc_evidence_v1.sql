-- live definition (pg_get_functiondef), overloads: 1

-- args: p_capture_id uuid, p_input jsonb, p_output jsonb
CREATE OR REPLACE FUNCTION public.r048m_store_structural_rpc_evidence_v1(p_capture_id uuid, p_input jsonb, p_output jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  -- A transaction-scoped lock prevents two concurrent first captures.
  PERFORM pg_catalog.pg_advisory_xact_lock(48048, 13);
  IF EXISTS (SELECT 1 FROM private.grammar_rpc_capture_v1) THEN
    RETURN false;
  END IF;
  IF p_capture_id IS NULL OR p_input IS NULL OR p_output IS NULL
     OR pg_catalog.jsonb_typeof(p_input) <> 'object'
     OR pg_catalog.jsonb_typeof(p_output) <> 'object'
     OR NOT (p_input ? 'rpcTokens')
     OR NOT (p_input ? 'structuralReleaseCode')
     OR NOT (p_input ? 'sentenceIndex') THEN
    RETURN false;
  END IF;
  INSERT INTO private.grammar_rpc_capture_v1(capture_id,rpc_input,rpc_output)
  VALUES(p_capture_id,p_input,p_output);
  RETURN true;
END;
$function$
