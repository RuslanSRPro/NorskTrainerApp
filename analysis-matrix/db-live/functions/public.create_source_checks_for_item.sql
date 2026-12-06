-- live definition (pg_get_functiondef), overloads: 1

-- args: p_item_id uuid, p_sources text[], p_stage text
CREATE OR REPLACE FUNCTION public.create_source_checks_for_item(p_item_id uuid, p_sources text[] DEFAULT ARRAY['NAOB'::text, 'Ordbokene'::text, 'Lexin'::text, 'Wiktionary'::text, 'Språkrådet'::text], p_stage text DEFAULT 'lemma'::text)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare
v_item record;
v_source text;
v_query text;
v_count integer := 0;
begin
select *
into v_item
from lexeme_processing_items
where id = p_item_id;

if v_item.id is null then
raise exception 'Processing item not found: %', p_item_id;
end if;

/*
IMPORTANT:
Expressions must preserve full multiword form.
Never reduce expression query to first token.
*/

if v_item.pos = 'expression' then
v_query := coalesce(
nullif(v_item.surface_form, ''),
nullif(v_item.raw_input, '')
);
else
v_query := coalesce(
nullif(v_item.normalized_lemma, ''),
nullif(v_item.normalized_input, ''),
nullif(v_item.surface_form, ''),
v_item.raw_input
);
end if;

foreach v_source in array p_sources loop
insert into lexeme_source_checks (
job_id,
item_id,
lexeme_id,
source,
stage,
query,
query_type,
status
)
values (
v_item.job_id,
v_item.id,
v_item.lexeme_id,
v_source,
p_stage,
trim(v_query),
p_stage,
'pending'
)
on conflict do nothing;

v_count := v_count + 1;

end loop;

return v_count;
end;
$function$
