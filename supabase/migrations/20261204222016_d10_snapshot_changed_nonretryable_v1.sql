-- C-1204-07: business snapshot mismatch must not trigger PostgREST serialization retries.
SET lock_timeout='3s';
SET statement_timeout='8s';
DO $patch$
DECLARE d text; anchor text := $a$raise exception using errcode = '40001', message = 'SNAPSHOT_CHANGED';$a$;
BEGIN
 d:=replace(pg_get_functiondef('public.get_completion_evidence_snapshot_v1(uuid,text,integer,text)'::regprocedure),chr(13),'');
 IF position($a$raise exception using errcode = 'P0001', message = 'SNAPSHOT_CHANGED';$a$ in d)>0 THEN RETURN; END IF;
 IF (length(d)-length(replace(d,anchor,'')))/length(anchor)<>1 THEN
  RAISE EXCEPTION 'SNAPSHOT_ERROR_ANCHOR_CHANGED';
 END IF;
 INSERT INTO private.d10_c1201_card_report_backup_v1(key,payload)
 VALUES('C-1204-07:snapshot-v1',jsonb_build_object('definition',d)) ON CONFLICT DO NOTHING;
 EXECUTE replace(d,anchor,$a$raise exception using errcode = 'P0001', message = 'SNAPSHOT_CHANGED';$a$);
END $patch$;
