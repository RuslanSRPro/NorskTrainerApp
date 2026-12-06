-- live definition (pg_get_functiondef), overloads: 1

-- args: p_limit integer
CREATE OR REPLACE FUNCTION public.enqueue_missing_semantic_enrichment(p_limit integer DEFAULT 1000)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
declare
  v_count integer;
begin
  insert into lexeme_semantic_enrichment (
    lexeme_id,
    status
  )
  select
    l.id,
    'pending'
  from lexemes l
  left join lexeme_semantic_enrichment se
    on se.lexeme_id = l.id
  where se.id is null
  limit p_limit;

  get diagnostics v_count = row_count;

  return v_count;
end;
$function$
