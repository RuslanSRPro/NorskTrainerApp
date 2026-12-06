-- live definition (pg_get_functiondef), overloads: 1

-- args: p_ordbokene_status text, p_naob_status text
CREATE OR REPLACE FUNCTION public.compute_expression_review_status(p_ordbokene_status text, p_naob_status text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select case
    when coalesce(p_ordbokene_status, 'not_listed') = 'expr_entry'
      or coalesce(p_naob_status, 'not_listed') = 'uttrykk'
      then 'verified'
    when coalesce(p_ordbokene_status, 'not_listed') = 'not_listed'
      and coalesce(p_naob_status, 'not_listed') = 'not_listed'
      then 'unverified'
    when coalesce(p_ordbokene_status, 'not_listed') = 'article_ref'
      and coalesce(p_naob_status, 'not_listed') = 'not_listed'
      then 'unverified'
    else 'partial'
  end;
$function$
