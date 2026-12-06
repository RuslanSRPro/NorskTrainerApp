-- live definition (pg_get_functiondef), overloads: 1

-- args: p_root_lemma text
CREATE OR REPLACE FUNCTION public.get_lexeme360_ready_expressions(p_root_lemma text)
 RETURNS TABLE(lexeme_id uuid, expression_id uuid, lemma text, pos text, expression_subtype text, verification_status text)
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select
    ec.lexeme_id,
    ec.id as expression_id,
    lx.lemma,
    lx.pos,
    ec.expression_subtype,
    ec.verification_status
  from public.expression_catalog ec
  join public.lexemes lx
    on lx.id = ec.lexeme_id
  where ec.root_lemma = lower(trim(regexp_replace(p_root_lemma, '^å\\s+', '', 'i')))
    and ec.lexeme_id is not null
    and ec.verification_status in ('multi_source', 'authoritative', 'usage_verified')
    and coalesce(lx.is_learning_lexeme, true) = true
    and coalesce(lx.dictionary_status, 'active') = 'active'
  order by ec.lemma;
$function$
