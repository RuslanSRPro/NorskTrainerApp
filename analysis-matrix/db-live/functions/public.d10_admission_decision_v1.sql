-- live definition (pg_get_functiondef), overloads: 1

-- args: p_evidence jsonb, p_lemma text, p_surface_form text, p_pos text, p_match_type text, p_verification_tier text
CREATE OR REPLACE FUNCTION public.d10_admission_decision_v1(p_evidence jsonb, p_lemma text, p_surface_form text DEFAULT NULL::text, p_pos text DEFAULT NULL::text, p_match_type text DEFAULT 'token'::text, p_verification_tier text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_decision jsonb := public.dictionary_admission_decision(
    p_lemma, p_surface_form, p_pos, p_match_type, p_verification_tier);
  v_pos text := lower(btrim(coalesce(p_pos, '')));
  v_ord jsonb := p_evidence -> 'Ordbokene';
  v_rule_pos text;
begin
  -- C-1122-06: a registered entry of another POS cannot authorize this card.
  -- A same-POS confirmed source can still override the other source's mismatch.
  if nullif(v_pos,'') is not null and v_pos <> 'expression'
     and exists (select 1 from jsonb_each(coalesce(p_evidence,'{}'::jsonb)) e
       where e.key in ('Ordbokene','NAOB','Lexin','Wiktionary')
         and e.value->>'found'='true' and e.value->>'registered_entry'='true'
         and e.value->'evidence'->>'pos_match'='mismatch')
     and not exists (select 1 from jsonb_each(coalesce(p_evidence,'{}'::jsonb)) e
       where e.key in ('Ordbokene','NAOB','Lexin','Wiktionary')
         and e.value->>'found'='true' and e.value->>'registered_entry'='true'
         and e.value->'evidence'->>'pos_match'='match'
         and e.value->'evidence'->>'requested_pos'=v_pos) then
    return jsonb_build_object('admit',false,'status','pos_unverified',
      'reason','CONFIRMED_ARTICLE_POS_CONFLICT');
  end if;
  -- C-1201-04: reference admission does not bypass the source/POS conflict guard above or unrelated vetoes.
  if public.d10_is_reference_pos_v1(p_pos) and (
       coalesce((v_decision->>'admit')::boolean,false)
       or v_decision->>'rule_type'='function_word'
       or v_decision->>'reason'='unknown_pos_requires_review') then
    return v_decision || jsonb_build_object('admit',true,'status','allowed','reason','function_word_reference',
      'function_word_reference',true,'function_word_reason','function_word_pos_reference');
  end if;
  if coalesce((v_decision ->> 'admit')::boolean, false)
     or v_decision ->> 'rule_type' is distinct from 'function_word' then
    return v_decision;
  end if;

  -- Only a rule written without a part of speech.
  select r.pos into v_rule_pos
  from public.dictionary_admission_rules r
  where r.id::text = v_decision ->> 'rule_id';
  if not found or v_rule_pos is not null then
    return v_decision;
  end if;

  -- Ordbøkene confirmed an own Bokmål article of this part of speech.
  if v_pos in ('noun', 'verb', 'adjective')
     and v_ord is not null
     and (v_ord ->> 'found') = 'true'
     and (v_ord ->> 'registered_entry') = 'true'
     and v_ord -> 'evidence' -> 'raw_preview' ->> 'dictionary_code' = 'bm'
     and lower(v_ord -> 'evidence' -> 'raw_preview' ->> 'pos') = v_pos
     and jsonb_typeof(v_ord -> 'evidence' -> 'raw_preview' -> 'article_ids') = 'array'
     and jsonb_array_length(v_ord -> 'evidence' -> 'raw_preview' -> 'article_ids') > 0 then
    return jsonb_build_object(
      'admit', true,
      'status', 'allowed',
      'reason', 'lexical_pos_ordbokene_article',
      'overridden_rule_id', v_decision ->> 'rule_id',
      'overridden_reason', v_decision ->> 'reason');
  end if;

  -- C-1117-01 (A): a function word becomes a reference card (full processing, not for learning: trigger on lexemes)
  return jsonb_build_object(
    'admit', true,
    'status', 'allowed',
    'reason', 'function_word_reference',
    'function_word_reference', true,
    'function_word_reason', v_decision ->> 'reason',
    'overridden_rule_id', v_decision ->> 'rule_id');
end;
$function$
