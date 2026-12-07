BEGIN;
SELECT 'A', public.d10_rebind_naob_homographs_v1('00000000-0000-0000-0000-00000000000a','[{"old_slug":"x_6","new_slug":"x_7","hgno":7}]',NULL);
SELECT pg_sleep(2);
COMMIT;
