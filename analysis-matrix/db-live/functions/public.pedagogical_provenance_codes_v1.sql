-- live definition (pg_get_functiondef), overloads: 1

-- args: p_fact jsonb
CREATE OR REPLACE FUNCTION public.pedagogical_provenance_codes_v1(p_fact jsonb)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select coalesce(jsonb_agg(distinct p->>'candidate_code' order by p->>'candidate_code') filter (where coalesce(p->>'candidate_code','')<>''),'[]'::jsonb)
from jsonb_array_elements(coalesce(p_fact->'provenance','[]'::jsonb)) p;
$function$
