-- live definition (pg_get_functiondef), overloads: 1

-- args: p_text text, p_max_window integer
CREATE OR REPLACE FUNCTION public.analyze_text_local_candidates(p_text text, p_max_window integer DEFAULT 4)
 RETURNS TABLE(match_kind text, matched_text text, normalized_text text, start_token integer, end_token integer, token_count integer, lexeme_id uuid, source_table text, match_type text, lemma text, surface_form text, pos text, confidence numeric)
 LANGUAGE sql
 STABLE
AS $function$
  with tokens as (
    select *
    from tokenize_text_simple(p_text)
    where normalized_token <> ''
  ),

  expressions as (
    select
      'expression'::text as match_kind,
      ew.matched_text,
      ew.normalized_text,
      ew.start_token,
      ew.end_token,
      ew.token_count,
      ew.expression_id as lexeme_id,
      'expression_catalog'::text as source_table,
      ew.match_type,
      ew.expression as lemma,
      ew.matched_text as surface_form,
      'expression'::text as pos,
      ew.confidence
    from find_expression_windows(p_text, p_max_window) ew
  ),

  occupied_tokens as (
    select distinct t.token_index
    from tokens t
    join expressions e
      on t.token_index between e.start_token and e.end_token
  ),

  single_candidates as (
    select
      'token'::text as match_kind,
      t.token as matched_text,
      t.normalized_token as normalized_text,
      t.token_index as start_token,
      t.token_index as end_token,
      1 as token_count,
      c.lexeme_id,
      c.source_table,
      c.match_type,
      c.lemma,
      c.surface_form,
      c.pos,
      c.confidence
    from tokens t
    left join occupied_tokens o
      on o.token_index = t.token_index
    join lateral find_local_lexeme_candidate(t.normalized_token) c
      on true
    where o.token_index is null
  )

  select * from expressions
  union all
  select * from single_candidates
  order by start_token, token_count desc, confidence desc;
$function$
