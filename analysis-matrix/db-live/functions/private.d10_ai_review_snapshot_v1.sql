-- live definition (pg_get_functiondef), overloads: 1

-- args: p_evidence jsonb, p_error text
CREATE OR REPLACE FUNCTION private.d10_ai_review_snapshot_v1(p_evidence jsonb, p_error text)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE v jsonb; diagnostic jsonb; n integer;
BEGIN
 IF jsonb_typeof(p_evidence->'ai_review')='object' THEN RETURN p_evidence->'ai_review'; END IF;
 BEGIN v:=p_error::jsonb; EXCEPTION WHEN invalid_text_representation THEN RETURN '{}'::jsonb; END;
 FOR n IN 1..6 LOOP
  CASE jsonb_typeof(v)
   WHEN 'array' THEN v:=v->0;
   WHEN 'string' THEN BEGIN v:=(v#>>'{}')::jsonb; EXCEPTION WHEN invalid_text_representation THEN RETURN '{}'::jsonb; END;
   WHEN 'object' THEN
    diagnostic:=coalesce(v->'sense_diagnostic',v#>'{review,sense_diagnostic}');
    IF jsonb_typeof(diagnostic)='object' THEN
     RETURN jsonb_build_object('error',coalesce(v->'error',v->'reason'),'sense_diagnostic',diagnostic,'refusal',diagnostic->'refusal');
    END IF;
    RETURN '{}'::jsonb;
   ELSE RETURN '{}'::jsonb;
  END CASE;
 END LOOP;
 RETURN '{}'::jsonb;
END $function$
