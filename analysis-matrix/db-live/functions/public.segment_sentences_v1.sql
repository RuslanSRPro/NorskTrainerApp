-- live definition (pg_get_functiondef), overloads: 1

-- args: p_text text
CREATE OR REPLACE FUNCTION public.segment_sentences_v1(p_text text)
 RETURNS TABLE(sentence_index integer, sentence_text text, start_char integer, end_char integer, start_source_token_index integer, end_source_token_index integer, boundary_type text, terminal_surface text, terminal_source_token_indices jsonb, is_complete boolean)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
  v_text text := coalesce(p_text,'');
  v_tokens jsonb := '[]'::jsonb;
  v_count integer := 0;
  v_i integer := 0;
  v_j integer;
  v_start_pos integer := 0;
  v_sentence_index integer := 0;
  v_token jsonb;
  v_next jsonb;
  v_boundary boolean;
  v_start_char integer;
  v_end_char integer;
  v_terminal text;
  v_terminal_indices jsonb;
  v_k integer;
begin
  select coalesce(jsonb_agg(jsonb_build_object(
    'token_index',t.token_index,
    'token_type',t.token_type,
    'surface',t.surface,
    'normalized_token',t.normalized_token,
    'start_char',t.start_char,
    'end_char',t.end_char,
    'is_sentence_terminal_candidate',t.is_sentence_terminal_candidate
  ) order by t.token_index),'[]'::jsonb)
  into v_tokens
  from public.tokenize_text_v2(v_text) t;

  v_count := jsonb_array_length(v_tokens);
  if v_count=0 then return; end if;

  while v_i < v_count loop
    v_token := v_tokens->v_i;
    v_boundary := false;

    if coalesce((v_token->>'is_sentence_terminal_candidate')::boolean,false) then
      if v_token->>'surface'='.' then
        v_boundary := not public.sentence_period_is_nonterminal_v1(v_tokens,v_i);
      else
        v_boundary := true;
      end if;
    end if;

    if v_boundary then
      v_j := v_i;

      -- One boundary may contain repeated terminal punctuation and then closing
      -- quotes/brackets: ?!, ..., .», !)
      while v_j+1 < v_count loop
        v_next := v_tokens->(v_j+1);
        if coalesce((v_next->>'is_sentence_terminal_candidate')::boolean,false)
           or v_next->>'surface' = any(array['"','”','’','''','»',')',']','}'])
        then
          v_j := v_j+1;
        else
          exit;
        end if;
      end loop;

      v_sentence_index := v_sentence_index+1;
      v_start_char := ((v_tokens->v_start_pos)->>'start_char')::integer;
      v_end_char := ((v_tokens->v_j)->>'end_char')::integer;
      v_terminal := '';
      v_terminal_indices := '[]'::jsonb;

      for v_k in v_i..v_j loop
        if coalesce(((v_tokens->v_k)->>'is_sentence_terminal_candidate')::boolean,false) then
          v_terminal := v_terminal || ((v_tokens->v_k)->>'surface');
          v_terminal_indices := v_terminal_indices || jsonb_build_array(((v_tokens->v_k)->>'token_index')::integer);
        end if;
      end loop;

      sentence_index := v_sentence_index;
      sentence_text := pg_catalog.substr(v_text,v_start_char+1,v_end_char-v_start_char);
      start_char := v_start_char;
      end_char := v_end_char;
      start_source_token_index := ((v_tokens->v_start_pos)->>'token_index')::integer;
      end_source_token_index := ((v_tokens->v_j)->>'token_index')::integer;
      boundary_type := 'terminal';
      terminal_surface := nullif(v_terminal,'');
      terminal_source_token_indices := v_terminal_indices;
      is_complete := true;
      return next;

      v_i := v_j+1;
      v_start_pos := v_i;
      continue;
    end if;

    v_i := v_i+1;
  end loop;

  -- Emit an unterminated final sentence at EOF.
  if v_start_pos < v_count then
    v_sentence_index := v_sentence_index+1;
    v_start_char := ((v_tokens->v_start_pos)->>'start_char')::integer;
    v_end_char := ((v_tokens->(v_count-1))->>'end_char')::integer;

    sentence_index := v_sentence_index;
    sentence_text := pg_catalog.substr(v_text,v_start_char+1,v_end_char-v_start_char);
    start_char := v_start_char;
    end_char := v_end_char;
    start_source_token_index := ((v_tokens->v_start_pos)->>'token_index')::integer;
    end_source_token_index := ((v_tokens->(v_count-1))->>'token_index')::integer;
    boundary_type := 'eof';
    terminal_surface := null;
    terminal_source_token_indices := '[]'::jsonb;
    is_complete := false;
    return next;
  end if;
end;
$function$
