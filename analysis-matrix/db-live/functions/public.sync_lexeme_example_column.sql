-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_id uuid
CREATE OR REPLACE FUNCTION public.sync_lexeme_example_column(p_lexeme_id uuid)
 RETURNS void
 LANGUAGE plpgsql
AS $function$
declare
  v_best_example text;
begin
  if p_lexeme_id is null then
    return;
  end if;

  select example_text into v_best_example
  from (
    select example_text, source, created_at
    from public.entity_examples
    where lexeme_id = p_lexeme_id
      and language_code = 'nb'

    union all

    select ee.example_text, ee.source, ee.created_at
    from public.entity_examples ee
    join public.expression_catalog ec on ec.id = ee.expression_id
    where ec.lexeme_id = p_lexeme_id
      and ee.language_code = 'nb'
  ) combined
  order by
    case lower(coalesce(source, ''))
      when 'manual_verified' then 1
      when 'naob' then 2
      when 'ordbokene' then 2
      when 'lexin' then 3
      when 'ai_fallback' then 4
      else 9
    end,
    created_at
  limit 1;

  update public.lexemes
  set
    example = coalesce(v_best_example, example),
    updated_at = now()
  where id = p_lexeme_id
    and example is distinct from coalesce(v_best_example, example);
end;
$function$
