-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lemma text, p_surface_form text, p_pos text, p_match_type text, p_verification_tier text
CREATE OR REPLACE FUNCTION public.dictionary_admission_decision(p_lemma text, p_surface_form text DEFAULT NULL::text, p_pos text DEFAULT NULL::text, p_match_type text DEFAULT 'token'::text, p_verification_tier text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
declare
  v_lemma text := lower(trim(coalesce(p_lemma, '')));
  v_surface text := lower(trim(coalesce(p_surface_form, '')));
  v_pos text := lower(trim(coalesce(p_pos, '')));
  v_match_type text := lower(trim(coalesce(p_match_type, 'token')));
  v_rule record;
begin
  if v_lemma = '' then
    return jsonb_build_object(
      'admit', false,
      'status', 'rejected',
      'reason', 'empty_lemma'
    );
  end if;

  -- Reject broken encoding before everything else.
  if v_lemma ~ '(Ã|Ð|Ñ)' or v_surface ~ '(Ã|Ð|Ñ)' then
    return jsonb_build_object(
      'admit', false,
      'status', 'rejected',
      'reason', 'bad_encoding'
    );
  end if;

  -- Reject one-letter tokens by default.
  if length(v_lemma) < 2 and not public.d10_is_reference_pos_v1(p_pos) then
    return jsonb_build_object(
      'admit', false,
      'status', 'rejected',
      'reason', 'too_short'
    );
  end if;

  -- Proper-name / capitalized unknown heuristic.
  if p_surface_form is not null
     and p_surface_form ~ '^[A-ZÆØÅ]'
     and v_pos in ('', 'unknown')
     and v_lemma = lower(p_surface_form) then
    return jsonb_build_object(
      'admit', false,
      'status', 'review',
      'reason', 'possible_proper_name'
    );
  end if;

  -- Explicit registry rule lookup.
  select *
  into v_rule
  from public.dictionary_admission_rules r
  where r.is_active = true
    and r.normalized_value = v_lemma
    and (r.match_type is null or r.match_type = v_match_type)
    and (r.pos is null or r.pos = v_pos)
  order by r.priority asc
  limit 1;

  if found then
    return jsonb_build_object(
      'admit', v_rule.action = 'allow',
      'status',
        case
          when v_rule.action = 'allow' then 'allowed'
          when v_rule.action = 'review' then 'review'
          else 'rejected'
        end,
      'reason', v_rule.reason,
      'rule_id', v_rule.id,
      'rule_type', v_rule.rule_type
    );
  end if;

  -- Verified expressions are allowed.
  if v_match_type = 'expression' then
    return jsonb_build_object(
      'admit', true,
      'status', 'allowed',
      'reason', 'verified_expression'
    );
  end if;

  -- C-1201-04: these POS are reference units, not learning units. Registry vetoes above are preserved.
  if public.d10_is_reference_pos_v1(p_pos) then
    return jsonb_build_object('admit',true,'status','allowed','reason','function_word_reference',
      'function_word_reference',true,'function_word_reason','function_word_pos_reference');
  end if;

  -- Main whitelist:
  -- only real learning lexical POS are auto-promoted.
  if v_pos in ('noun', 'verb', 'adjective', 'adverb') then
    return jsonb_build_object(
      'admit', true,
      'status', 'allowed',
      'reason', 'lexical_pos_whitelist'
    );
  end if;

  -- Unknown POS is never automatically admitted anymore.
  return jsonb_build_object(
    'admit', false,
    'status', 'review',
    'reason', 'unknown_pos_requires_review'
  );
end;
$function$
