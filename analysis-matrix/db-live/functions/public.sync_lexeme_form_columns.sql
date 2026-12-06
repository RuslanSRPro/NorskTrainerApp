-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_id uuid
CREATE OR REPLACE FUNCTION public.sync_lexeme_form_columns(p_lexeme_id uuid)
 RETURNS void
 LANGUAGE plpgsql
AS $function$
declare
  v_pos text;
  v_alternates jsonb;

  v_infinitiv text;
  v_presens   text;
  v_preteritum text;
  v_perfektum text;

  v_ubest_entall   text;
  v_best_entall    text;
  v_ubest_flertall text;
  v_best_flertall  text;

  v_positiv        text;
  v_intetkjonn     text;
  v_flertall_adj   text;
  v_komparativ     text;
  v_superlativ     text;
  v_best_superlativ text;
begin
  if p_lexeme_id is null then
    return;
  end if;

  select pos into v_pos from public.lexemes where id = p_lexeme_id;
  if v_pos is null then
    return;
  end if;

  -- Полный сырой дамп ВСЕХ форм этой лексемы, сгруппированный по form_key —
  -- источник для будущей визуализации альтернатив/омонимии, не теряет
  -- ничего из lexeme_form_variants, независимо от того, что попало в
  -- плоские колонки ниже.
  select jsonb_object_agg(form_key, forms) into v_alternates
  from (
    select
      form_key,
      jsonb_agg(
        jsonb_build_object(
          'value', value,
          'variant_rank', variant_rank,
          'variant_type', variant_type,
          'is_irregular', is_irregular
        )
        order by variant_rank
      ) as forms
    from public.lexeme_form_variants
    where lexeme_id = p_lexeme_id
    group by form_key
  ) grouped;

  if v_pos = 'verb' then
    -- Приоритет: точное совпадение нового (английского) form_key с
    -- variant_rank=0, затем старое норвежское имя (легаси-записи до
    -- сегодняшнего forms-enrichment-worker), затем любой ранг по возрастанию.
    select value into v_infinitiv
    from public.lexeme_form_variants
    where lexeme_id = p_lexeme_id and form_key in ('infinitive', 'infinitiv')
    order by (form_key = 'infinitive')::int desc, variant_rank asc
    limit 1;

    select value into v_presens
    from public.lexeme_form_variants
    where lexeme_id = p_lexeme_id and form_key in ('present', 'presens')
    order by (form_key = 'present')::int desc, variant_rank asc
    limit 1;

    select value into v_preteritum
    from public.lexeme_form_variants
    where lexeme_id = p_lexeme_id and form_key in ('past', 'preteritum')
    order by (form_key = 'past')::int desc, variant_rank asc
    limit 1;

    select value into v_perfektum
    from public.lexeme_form_variants
    where lexeme_id = p_lexeme_id and form_key in ('present_perfect', 'perfektum')
    order by (form_key = 'present_perfect')::int desc, variant_rank asc
    limit 1;

    update public.verb_forms
    set
      infinitiv  = coalesce(v_infinitiv, infinitiv),
      presens    = coalesce(v_presens, presens),
      preteritum = coalesce(v_preteritum, preteritum),
      perfektum  = coalesce(v_perfektum, perfektum),
      alternates = coalesce(v_alternates, alternates)
    where lexeme_id = p_lexeme_id;

    if not found then
      insert into public.verb_forms (lexeme_id, infinitiv, presens, preteritum, perfektum, alternates)
      values (p_lexeme_id, v_infinitiv, v_presens, v_preteritum, v_perfektum, v_alternates)
      on conflict (lexeme_id) do update set
        infinitiv  = coalesce(excluded.infinitiv, verb_forms.infinitiv),
        presens    = coalesce(excluded.presens, verb_forms.presens),
        preteritum = coalesce(excluded.preteritum, verb_forms.preteritum),
        perfektum  = coalesce(excluded.perfektum, verb_forms.perfektum),
        alternates = coalesce(excluded.alternates, verb_forms.alternates);
    end if;

  elsif v_pos = 'noun' then
    select value into v_ubest_entall
    from public.lexeme_form_variants
    where lexeme_id = p_lexeme_id and form_key = 'singular_indefinite'
    order by variant_rank asc limit 1;

    select value into v_best_entall
    from public.lexeme_form_variants
    where lexeme_id = p_lexeme_id and form_key = 'singular_definite'
    order by variant_rank asc limit 1;

    select value into v_ubest_flertall
    from public.lexeme_form_variants
    where lexeme_id = p_lexeme_id and form_key = 'plural_indefinite'
    order by variant_rank asc limit 1;

    select value into v_best_flertall
    from public.lexeme_form_variants
    where lexeme_id = p_lexeme_id and form_key = 'plural_definite'
    order by variant_rank asc limit 1;

    update public.noun_forms
    set
      ubest_entall   = coalesce(v_ubest_entall, ubest_entall),
      best_entall    = coalesce(v_best_entall, best_entall),
      ubest_flertall = coalesce(v_ubest_flertall, ubest_flertall),
      best_flertall  = coalesce(v_best_flertall, best_flertall),
      alternates     = coalesce(v_alternates, alternates)
    where lexeme_id = p_lexeme_id;

    if not found then
      insert into public.noun_forms (lexeme_id, ubest_entall, best_entall, ubest_flertall, best_flertall, alternates)
      values (p_lexeme_id, v_ubest_entall, v_best_entall, v_ubest_flertall, v_best_flertall, v_alternates)
      on conflict (lexeme_id) do update set
        ubest_entall   = coalesce(excluded.ubest_entall, noun_forms.ubest_entall),
        best_entall    = coalesce(excluded.best_entall, noun_forms.best_entall),
        ubest_flertall = coalesce(excluded.ubest_flertall, noun_forms.ubest_flertall),
        best_flertall  = coalesce(excluded.best_flertall, noun_forms.best_flertall),
        alternates     = coalesce(excluded.alternates, noun_forms.alternates);
    end if;

  elsif v_pos = 'adjective' then
    -- positiv: словарная/цитатная форма (felleskjønn = общий род в
    -- норвежском — это и есть стандартная "начальная форма прилагательного",
    -- не отдельный частный случай рода).
    select value into v_positiv
    from public.lexeme_form_variants
    where lexeme_id = p_lexeme_id and form_key = 'positive_common'
    order by variant_rank asc limit 1;

    select value into v_intetkjonn
    from public.lexeme_form_variants
    where lexeme_id = p_lexeme_id and form_key = 'positive_neuter'
    order by variant_rank asc limit 1;

    select value into v_flertall_adj
    from public.lexeme_form_variants
    where lexeme_id = p_lexeme_id and form_key = 'positive_plural'
    order by variant_rank asc limit 1;

    -- Комаратив/суперлатив: предпочитаем основной вариант, а не
    -- "mer/mest"-alternative (те попадут в alternates автоматически).
    select value into v_komparativ
    from public.lexeme_form_variants
    where lexeme_id = p_lexeme_id and form_key = 'comparative'
    order by variant_rank asc limit 1;

    select value into v_superlativ
    from public.lexeme_form_variants
    where lexeme_id = p_lexeme_id and form_key = 'superlative'
    order by variant_rank asc limit 1;

    select value into v_best_superlativ
    from public.lexeme_form_variants
    where lexeme_id = p_lexeme_id and form_key = 'superlative_definite'
    order by variant_rank asc limit 1;

    update public.adjective_forms
    set
      positiv         = coalesce(v_positiv, positiv),
      intetkjonn      = coalesce(v_intetkjonn, intetkjonn),
      flertall        = coalesce(v_flertall_adj, flertall),
      komparativ      = coalesce(v_komparativ, komparativ),
      superlativ      = coalesce(v_superlativ, superlativ),
      best_superlativ = coalesce(v_best_superlativ, best_superlativ),
      alternates      = coalesce(v_alternates, alternates)
    where lexeme_id = p_lexeme_id;

    if not found then
      insert into public.adjective_forms (
        lexeme_id, positiv, intetkjonn, flertall, komparativ, superlativ, best_superlativ, alternates
      )
      values (
        p_lexeme_id, v_positiv, v_intetkjonn, v_flertall_adj, v_komparativ, v_superlativ, v_best_superlativ, v_alternates
      )
      on conflict (lexeme_id) do update set
        positiv         = coalesce(excluded.positiv, adjective_forms.positiv),
        intetkjonn      = coalesce(excluded.intetkjonn, adjective_forms.intetkjonn),
        flertall        = coalesce(excluded.flertall, adjective_forms.flertall),
        komparativ      = coalesce(excluded.komparativ, adjective_forms.komparativ),
        superlativ      = coalesce(excluded.superlativ, adjective_forms.superlativ),
        best_superlativ = coalesce(excluded.best_superlativ, adjective_forms.best_superlativ),
        alternates      = coalesce(excluded.alternates, adjective_forms.alternates);
    end if;
  end if;
  -- pos не verb/noun/adjective (expression и т.д.) — форм не существует
  -- по природе, ничего не делаем.
end;
$function$
