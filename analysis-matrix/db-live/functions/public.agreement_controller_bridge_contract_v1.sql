-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.agreement_controller_bridge_contract_v1()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
select jsonb_build_object(
 'version','agreement-controller-bridge-v1',
 'role','canonicalize already-existing structural agreement_controller evidence; no new controller inference',
 'source','language_graph.dependencies relation=agreement_controller + resolved AP/NP spans',
 'output','language_graph.agreement_controller_bridge_v1.relations',
 'authoritative_policy','only legacy structural agreement_controller edges whose adjective token is the head of a resolved AP and whose noun token is the head of a resolved NP containing that AP',
 'negative_policy','predicative AP without existing agreement_controller is not converted into attributive agreement',
 'features','selected Morphology V1 readings only',
 'non_goals',jsonb_build_array('predicative agreement','coordination agreement','long-distance agreement','new morphology selection')
);
$function$
