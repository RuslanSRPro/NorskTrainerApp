-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION private.d10_expression_zipf_shift_v1()
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
AS $function$ SELECT 1.3::numeric $function$
