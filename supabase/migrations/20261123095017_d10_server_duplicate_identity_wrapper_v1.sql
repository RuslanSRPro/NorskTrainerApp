SET lock_timeout='5s'; SET statement_timeout='10s';
CREATE OR REPLACE FUNCTION public.d10_server_canonical_card_id_v1(p_id uuid)
RETURNS uuid LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,private AS $f$
 SELECT private.d10_canonical_card_id_v1(p_id)
$f$;
REVOKE ALL ON FUNCTION public.d10_server_canonical_card_id_v1(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.d10_server_canonical_card_id_v1(uuid) TO service_role;
DO $guard$ DECLARE d text;BEGIN
 d:=pg_get_functiondef('public.sync_expression_to_lexemes(uuid)'::regprocedure);
 IF position('public.d10_server_canonical_card_id_v1' in d)>0 THEN RETURN;END IF;
 IF array_length(string_to_array(d,'private.d10_canonical_card_id_v1'),1)-1<>2 THEN RAISE EXCEPTION 'SYNC_WRAPPER_SCOPE_CHANGED';END IF;
 INSERT INTO private.d10_duplicate_policy_backup_v1(key,payload) VALUES('function:sync-before-server-wrapper',jsonb_build_object('definition',d)) ON CONFLICT DO NOTHING;
 EXECUTE replace(d,'private.d10_canonical_card_id_v1','public.d10_server_canonical_card_id_v1');
END $guard$;
