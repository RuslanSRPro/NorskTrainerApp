-- live definition (pg_get_functiondef), overloads: 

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
  if coalesce((v_decision ->> 'admit')::boolean, false)
     or v_decision ->> 'rule_type' is distinct from 'function_word'
     or v_pos not in ('noun', 'verb', 'adjective')
     or v_ord is null then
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
  if (v_ord ->> 'found') = 'true'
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

  return v_decision;
end;
$function$
