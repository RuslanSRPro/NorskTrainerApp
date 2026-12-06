-- live definition (pg_get_functiondef), overloads: 1

-- args: p_entity_table text, p_entity_id uuid
CREATE OR REPLACE FUNCTION public.d10_entity_content_v1(p_entity_table text, p_entity_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_is_lexeme boolean := p_entity_table = 'lexemes';
  v_card jsonb;
  v_translations jsonb;
  v_forms jsonb;
  v_naob jsonb;
  v_examples jsonb;
begin
  if v_is_lexeme then
    select jsonb_strip_nulls(jsonb_build_object(
             'translation_ua', l.translation_ua,
             'translation_en', l.translation_en,
             'example', l.example))
      into v_card
      from public.lexemes l where l.id = p_entity_id;
  elsif p_entity_table = 'expression_catalog' then
    v_card := '{}'::jsonb;
  else
    return '{}'::jsonb;
  end if;

  select jsonb_object_agg(t.language_code, t.items)
    into v_translations
    from (
      select et.language_code,
             jsonb_agg(
               coalesce(nullif(et.canonical_translation, ''), et.translation, '')
                 || coalesce(' [' || et.source || ']', '')
               order by et.translation_rank nulls last, et.sense_rank nulls last, et.id
             ) as items
        from public.entity_translations et
       where et.language_code in ('uk', 'en')
         and case when v_is_lexeme then et.lexeme_id = p_entity_id
                  else et.expression_id = p_entity_id end
       group by et.language_code
    ) t;

  if v_is_lexeme then
    select jsonb_object_agg(f.form_key, f.vals)
      into v_forms
      from (
        select d.form_key,
               string_agg(distinct array_to_string(d.primary_values, '/')
                 || case when cardinality(d.alternative_values) > 0
                         then ' (' || array_to_string(d.alternative_values, '/') || ')' else '' end,
                 ' | ') as vals
          from public.lexeme_form_display_v2 d
         where d.lexeme_id = p_entity_id and d.dictionary_code = 'bm'
         group by d.form_key
      ) f;

    if to_regclass('public.lexeme_naob_forms_v1') is not null then
      execute $q$
        select jsonb_object_agg(n.form_key,
                 array_to_string(n.primary_values, '/')
                 || case when cardinality(n.alternative_values) > 0
                         then ' (' || array_to_string(n.alternative_values, '/') || ')' else '' end)
          from public.lexeme_naob_forms_v1 n
         where n.lexeme_id = $1
      $q$ into v_naob using p_entity_id;
    end if;
  end if;

  select jsonb_agg(x.e order by x.ord)
    into v_examples
    from (
      select ee.example_text || coalesce(' — ' || nullif(ee.translation_uk, ''), '') as e,
             row_number() over (order by ee.created_at, ee.id) as ord
        from public.entity_examples ee
       where case when v_is_lexeme then ee.lexeme_id = p_entity_id
                  else ee.expression_id = p_entity_id end
       order by ee.created_at, ee.id
       limit 5
    ) x;

  return jsonb_strip_nulls(jsonb_build_object(
    'card', nullif(v_card, '{}'::jsonb),
    'translations', v_translations,
    'forms', v_forms,
    'naob_forms', v_naob,
    'examples', v_examples));
end;
$function$
