-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid, p_sources text[], p_stage text
CREATE OR REPLACE FUNCTION public.create_source_checks_for_job(p_job_id uuid, p_sources text[] DEFAULT ARRAY['NAOB'::text, 'Ordbokene'::text, 'Lexin'::text, 'Wiktionary'::text, 'Språkrådet'::text], p_stage text DEFAULT 'lemma'::text)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare
  v_item record;
  v_total integer := 0;
begin
  for v_item in
    select id
    from lexeme_processing_items
    where job_id = p_job_id
  loop
    v_total := v_total + create_source_checks_for_item(
      v_item.id,
      p_sources,
      p_stage
    );
  end loop;

  return v_total;
end;
$function$
