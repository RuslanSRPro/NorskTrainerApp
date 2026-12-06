-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.expression_catalog_recompute_review_status()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
begin
  new.expression_review_status := public.compute_expression_review_status(
    new.ordbokene_status,
    new.naob_status
  );
  -- D10 13.10.2026: own exact Ordbokene sub-article confirmed for this
  -- expression (expression_source_evidence ordbokene / own_article).
  if new.expression_review_status = 'partial'
     and new.ordbokene_status = 'sub_article'
     and new.id is not null
     and exists (select 1 from public.expression_source_evidence s
                 where s.expression_id = new.id and s.lexeme_id is null
                   and s.source = 'ordbokene' and s.source_status = 'own_article') then
    new.expression_review_status := 'verified';
  end if;
  return new;
end;
$function$
