-- live definition (pg_get_functiondef), overloads: 1

-- args: p_form_key text
CREATE OR REPLACE FUNCTION public.morph_form_key_features_v1(p_form_key text)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select case p_form_key
 when 'positive_common' then jsonb_build_object('Degree','Pos','Gender','Com','Number','Sing','Definite','Ind')
 when 'positive_neuter' then jsonb_build_object('Degree','Pos','Gender','Neut','Number','Sing','Definite','Ind')
 when 'positive_plural' then jsonb_build_object('Degree','Pos','Number','Plur')
 when 'positive_definite' then jsonb_build_object('Degree','Pos','Definite','Def')
 when 'comparative' then jsonb_build_object('Degree','Cmp')
 when 'superlative' then jsonb_build_object('Degree','Sup')
 when 'superlative_definite' then jsonb_build_object('Degree','Sup','Definite','Def')
 else null end;
$function$
