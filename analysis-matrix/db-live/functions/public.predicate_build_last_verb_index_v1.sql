-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb, p_indices jsonb
CREATE OR REPLACE FUNCTION public.predicate_build_last_verb_index_v1(p_analysis jsonb, p_indices jsonb)
 RETURNS integer
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select max(s.i) from (select e.value::integer i from jsonb_array_elements_text(coalesce(p_indices,'[]'::jsonb)) e(value)) s
where public.construction_recognition_refined_pos_v1(p_analysis,s.i)='verb';
$function$
