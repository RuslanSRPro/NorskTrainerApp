BEGIN;
CREATE OR REPLACE FUNCTION private.d10_expression_identity_key_v1()
RETURNS trigger LANGUAGE plpgsql SET search_path = pg_catalog AS $fn$
BEGIN
 NEW.normalized_key := regexp_replace(
   regexp_replace(lower(btrim(NEW.normalized_key)), '\s+', ' ', 'g'), '^å ', '');
 RETURN NEW;
END $fn$;
DROP TRIGGER IF EXISTS trg_d10_expression_identity_key_v1 ON public.expression_catalog;
CREATE TRIGGER trg_d10_expression_identity_key_v1
BEFORE INSERT OR UPDATE OF normalized_key ON public.expression_catalog
FOR EACH ROW EXECUTE FUNCTION private.d10_expression_identity_key_v1();
COMMIT;
SELECT tgname FROM pg_trigger
WHERE tgrelid='public.expression_catalog'::regclass AND tgname='trg_d10_expression_identity_key_v1';
