-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.constraint_pruning_contract_v1()
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select jsonb_build_object(
 'version','constraint-pruning-contract-v1',
 'principle','Generate structurally possible analyses, then remove incompatible analyses with source-backed hard constraints before using weaker lexical/semantic evidence.',
 'strength_order',jsonb_build_array('hard','categorical','strong','supporting','preference'),
 'resolution_policy','Resolve only when exactly one surviving candidate has sufficient positive evidence and no unresolved hard blocker; otherwise preserve ambiguity.',
 'negative_policy','Absence of a licensing fact is not automatically a grammatical error; it may mean lexical coverage or capability is incomplete.',
 'learner_error_policy','Parser uncertainty, missing lexical mapping, missing valency and unresolved attachment are never learner errors.',
 'external_parser_policy','External statistical/AI parser outputs may later add evidence but cannot override source-verified hard constraints.'
);
$function$
