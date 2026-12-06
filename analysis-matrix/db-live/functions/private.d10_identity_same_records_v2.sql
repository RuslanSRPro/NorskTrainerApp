-- live definition (pg_get_functiondef), overloads: 1

-- args: a uuid, b uuid
CREATE OR REPLACE FUNCTION private.d10_identity_same_records_v2(a uuid, b uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
 WITH sets AS(SELECT private.d10_identity_own_records_v2(a) aa,private.d10_identity_own_records_v2(b) bb)
 SELECT CASE WHEN ARRAY(SELECT x FROM unnest(aa) x WHERE x LIKE 'Ordbokene:%') <> '{}' AND ARRAY(SELECT x FROM unnest(bb) x WHERE x LIKE 'Ordbokene:%') <> '{}' THEN ARRAY(SELECT x FROM unnest(aa) x WHERE x LIKE 'Ordbokene:%') = ARRAY(SELECT x FROM unnest(bb) x WHERE x LIKE 'Ordbokene:%') ELSE aa&&bb AND NOT EXISTS(
  SELECT 1 FROM unnest(ARRAY['Ordbokene:','NAOB:','Lexin:']) prefix
  WHERE EXISTS(SELECT 1 FROM unnest(aa) x WHERE x LIKE prefix||'%')
    AND EXISTS(SELECT 1 FROM unnest(bb) x WHERE x LIKE prefix||'%')
    AND ARRAY(SELECT x FROM unnest(aa) x WHERE x LIKE prefix||'%' ORDER BY x)
       IS DISTINCT FROM ARRAY(SELECT x FROM unnest(bb) x WHERE x LIKE prefix||'%' ORDER BY x)) END FROM sets;
$function$
