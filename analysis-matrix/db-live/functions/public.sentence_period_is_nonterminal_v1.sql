-- live definition (pg_get_functiondef), overloads: 1

-- args: p_tokens jsonb, p_pos integer
CREATE OR REPLACE FUNCTION public.sentence_period_is_nonterminal_v1(p_tokens jsonb, p_pos integer)
 RETURNS boolean
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare
  v_count integer := jsonb_array_length(coalesce(p_tokens,'[]'::jsonb));
  v_prev jsonb;
  v_prev2 jsonb;
  v_prev3 jsonb;
  v_next jsonb;
  v_next2 jsonb;
  v_prev_norm text;
  v_next_norm text;
  v_chain text;
  v_next_surface text;
begin
  if p_pos < 0 or p_pos >= v_count then return false; end if;
  if p_tokens->p_pos->>'surface' <> '.' then return false; end if;

  if p_pos > 0 then v_prev := p_tokens->(p_pos-1); end if;
  if p_pos > 1 then v_prev2 := p_tokens->(p_pos-2); end if;
  if p_pos > 2 then v_prev3 := p_tokens->(p_pos-3); end if;
  if p_pos+1 < v_count then v_next := p_tokens->(p_pos+1); end if;
  if p_pos+2 < v_count then v_next2 := p_tokens->(p_pos+2); end if;

  v_prev_norm := coalesce(v_prev->>'normalized_token', pg_catalog.lower(v_prev->>'surface'));
  v_next_norm := coalesce(v_next->>'normalized_token', pg_catalog.lower(v_next->>'surface'));
  v_next_surface := v_next->>'surface';

  -- Numeric dotted sequences such as 2.1 or 30.08.2026 are not sentence boundaries.
  if v_prev->>'token_type'='number' and v_next->>'token_type'='number' then
    return true;
  end if;

  -- High-confidence prefix abbreviations. These normally require a following complement.
  if v_prev->>'token_type'='word'
     and v_prev_norm = any(array['kl','ca','nr','dr','prof','fig','kap'])
     and v_next is not null
  then
    return true;
  end if;

  -- Initials: A. Hansen / J. K. Rowling style local boundary suppression.
  if v_prev->>'token_type'='word'
     and pg_catalog.length(v_prev->>'surface')=1
     and v_next->>'token_type'='word'
  then
    return true;
  end if;

  -- First internal dot in explicitly supported compound abbreviations.
  if v_prev->>'token_type'='word'
     and v_next->>'token_type'='word'
     and v_next2->>'surface'='.'
     and (v_prev_norm || '.' || v_next_norm) = any(array['f.eks','bl.a','m.m','o.l'])
  then
    return true;
  end if;

  -- Final dot in supported compound abbreviations. Suppress only when the
  -- following token is lowercase/uncased or numeric; proper-name/sentence-end
  -- ambiguity is intentionally deferred beyond V1.
  if v_prev3->>'token_type'='word'
     and v_prev2->>'surface'='.'
     and v_prev->>'token_type'='word'
  then
    v_chain := coalesce(v_prev3->>'normalized_token',pg_catalog.lower(v_prev3->>'surface'))
               || '.' || v_prev_norm;
    if v_chain = any(array['f.eks','bl.a','m.m','o.l'])
       and v_next is not null
       and (
         v_next->>'token_type'='number'
         or (v_next->>'token_type'='word' and v_next_surface=pg_catalog.lower(v_next_surface))
       )
    then
      return true;
    end if;
  end if;

  return false;
end;
$function$
