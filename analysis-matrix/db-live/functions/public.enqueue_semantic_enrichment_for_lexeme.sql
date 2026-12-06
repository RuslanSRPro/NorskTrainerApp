-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_id uuid
CREATE OR REPLACE FUNCTION public.enqueue_semantic_enrichment_for_lexeme(p_lexeme_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
begin
  insert into lexeme_semantic_enrichment (
    lexeme_id,
    status
  )
  values (
    p_lexeme_id,
    'pending'
  )
  on conflict (lexeme_id) do nothing;
end;
$function$
