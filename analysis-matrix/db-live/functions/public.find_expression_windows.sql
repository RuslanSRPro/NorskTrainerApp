-- live definition (pg_get_functiondef), overloads: 1

-- args: p_text text, p_max_window integer
CREATE OR REPLACE FUNCTION public.find_expression_windows(p_text text, p_max_window integer DEFAULT 4)
 RETURNS TABLE(matched_text text, normalized_text text, start_token integer, end_token integer, token_count integer, expression_id uuid, expression text, match_type text, confidence numeric)
 LANGUAGE sql
 STABLE
AS $function$
  with tokens as (
    select *
    from tokenize_text_simple(p_text)
    where normalized_token <> ''
  ),

  windows as (
    select
      t1.token_index as start_token,
      t2.token_index as end_token,
      count(*)::integer as token_count,
      string_agg(t.token, ' ' order by t.token_index) as matched_text,
      normalize_text_match(
        string_agg(t.normalized_token, ' ' order by t.token_index)
      ) as normalized_text
    from tokens t1
    join tokens t2
      on t2.token_index >= t1.token_index
     and t2.token_index < t1.token_index + p_max_window
    join tokens t
      on t.token_index between t1.token_index and t2.token_index
    group by t1.token_index, t2.token_index
  ),

  expression_hits as (
    select
      w.matched_text,
      w.normalized_text,
      w.start_token,
      w.end_token,
      w.token_count,
      e.id as expression_id,
      coalesce(e.display_form, e.lemma) as expression,
      'exact_expression_window'::text as match_type,
      case
        when w.token_count >= 3 then 1.0::numeric
        when w.token_count = 2 then 0.94::numeric
        else 0.85::numeric
      end as confidence
    from windows w
    join expression_catalog e
      on normalize_text_match(coalesce(e.normalized_key, e.lemma)) = w.normalized_text
      or normalize_text_match(coalesce(e.display_form, e.lemma)) = w.normalized_text
    where w.token_count >= 2
  ),

  ranked as (
    select
      *,
      row_number() over (
        partition by start_token
        order by token_count desc, confidence desc
      ) as rn
    from expression_hits
  )

  select
    matched_text,
    normalized_text,
    start_token,
    end_token,
    token_count,
    expression_id,
    expression,
    match_type,
    confidence
  from ranked
  where rn = 1
  order by start_token;
$function$
