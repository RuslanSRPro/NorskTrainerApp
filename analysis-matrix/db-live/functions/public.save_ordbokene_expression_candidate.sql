-- live definition (pg_get_functiondef), overloads: 2

-- args: p_parent_article_id bigint, p_parent_dictionary_code text, p_parent_lemma text, p_candidate_article_id bigint, p_candidate_dictionary_code text, p_lemma text, p_normalized_key text, p_word_class text, p_article_type text, p_definition_preview text, p_examples jsonb, p_payload jsonb
CREATE OR REPLACE FUNCTION public.save_ordbokene_expression_candidate(p_parent_article_id bigint, p_parent_dictionary_code text, p_parent_lemma text, p_candidate_article_id bigint, p_candidate_dictionary_code text, p_lemma text, p_normalized_key text, p_word_class text, p_article_type text, p_definition_preview text, p_examples jsonb, p_payload jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
begin
  insert into public.ordbokene_expression_candidates (
    parent_article_id,
    parent_dictionary_code,
    parent_lemma,

    candidate_article_id,
    candidate_dictionary_code,

    lemma,
    normalized_key,

    word_class,
    article_type,

    definition_preview,
    examples,
    payload,
    updated_at
  )
  values (
    p_parent_article_id,
    p_parent_dictionary_code,
    p_parent_lemma,

    p_candidate_article_id,
    p_candidate_dictionary_code,

    p_lemma,
    p_normalized_key,

    p_word_class,
    p_article_type,

    p_definition_preview,
    coalesce(p_examples, '[]'::jsonb),
    p_payload,
    now()
  )
  on conflict (
    parent_article_id,
    parent_dictionary_code,
    candidate_article_id,
    candidate_dictionary_code
  )
  do update set
    parent_lemma = excluded.parent_lemma,
    lemma = excluded.lemma,
    normalized_key = excluded.normalized_key,
    word_class = excluded.word_class,
    article_type = excluded.article_type,
    definition_preview = excluded.definition_preview,
    examples = excluded.examples,
    payload = excluded.payload,
    updated_at = now();
end;
$function$

-- args: p_parent_article_id bigint, p_parent_dictionary_code text, p_parent_lemma text, p_candidate_article_id bigint, p_candidate_dictionary_code text, p_lemma text, p_normalized_key text, p_word_class text, p_article_type text, p_definition_preview text, p_examples jsonb, p_payload jsonb, p_candidate_kind text
CREATE OR REPLACE FUNCTION public.save_ordbokene_expression_candidate(p_parent_article_id bigint, p_parent_dictionary_code text, p_parent_lemma text, p_candidate_article_id bigint, p_candidate_dictionary_code text, p_lemma text, p_normalized_key text, p_word_class text, p_article_type text, p_definition_preview text, p_examples jsonb, p_payload jsonb, p_candidate_kind text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
begin
  insert into public.ordbokene_expression_candidates (
    parent_article_id,
    parent_dictionary_code,
    parent_lemma,

    candidate_article_id,
    candidate_dictionary_code,

    lemma,
    normalized_key,

    word_class,
    article_type,

    definition_preview,
    examples,
    payload,
    candidate_kind,
    updated_at
  )
  values (
    p_parent_article_id,
    p_parent_dictionary_code,
    p_parent_lemma,

    p_candidate_article_id,
    p_candidate_dictionary_code,

    p_lemma,
    p_normalized_key,

    p_word_class,
    p_article_type,

    p_definition_preview,
    coalesce(p_examples, '[]'::jsonb),
    p_payload,
    p_candidate_kind,
    now()
  )
  on conflict (
    parent_article_id,
    parent_dictionary_code,
    candidate_article_id,
    candidate_dictionary_code
  )
  do update set
    parent_lemma = excluded.parent_lemma,
    lemma = excluded.lemma,
    normalized_key = excluded.normalized_key,
    word_class = excluded.word_class,
    article_type = excluded.article_type,
    definition_preview = excluded.definition_preview,
    examples = excluded.examples,
    payload = excluded.payload,
    candidate_kind = excluded.candidate_kind,
    updated_at = now();
end;
$function$
