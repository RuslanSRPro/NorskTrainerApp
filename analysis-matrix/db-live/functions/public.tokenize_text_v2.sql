-- live definition (pg_get_functiondef), overloads: 1

-- args: p_text text
CREATE OR REPLACE FUNCTION public.tokenize_text_v2(p_text text)
 RETURNS TABLE(token_index integer, token_type text, surface text, normalized_token text, start_char integer, end_char integer, is_sentence_terminal_candidate boolean)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
  v_text text := coalesce(p_text, '');
  v_len integer := pg_catalog.length(coalesce(p_text, ''));
  v_i integer := 1;
  v_start integer;
  v_idx integer := 0;
  v_ch text;
  v_next text;
  v_surface text;
begin
  while v_i <= v_len loop
    v_ch := pg_catalog.substr(v_text, v_i, 1);

    if v_ch ~ '[[:space:]]' then
      v_i := v_i + 1;
      continue;
    end if;

    v_idx := v_idx + 1;

    -- NUMBER V1 boundary: a contiguous ASCII digit run is one NUMBER token.
    -- Decimal separators, time separators, signs, percent and date separators
    -- remain separate tokens and are intentionally interpreted downstream.
    if v_ch ~ '[0-9]' then
      v_start := v_i;
      v_surface := '';
      while v_i <= v_len loop
        v_ch := pg_catalog.substr(v_text, v_i, 1);
        exit when v_ch !~ '[0-9]';
        v_surface := v_surface || v_ch;
        v_i := v_i + 1;
      end loop;

      token_index := v_idx;
      token_type := 'number';
      surface := v_surface;
      normalized_token := v_surface;
      start_char := v_start - 1;
      end_char := v_i - 1;
      is_sentence_terminal_candidate := false;
      return next;
      continue;
    end if;

    -- WORD: alphabetic/alphanumeric word run excluding a leading digit.
    -- Hyphen and apostrophe remain internal only between alphanumeric chars.
    if v_ch ~ '[[:alpha:]]' then
      v_start := v_i;
      v_surface := '';

      while v_i <= v_len loop
        v_ch := pg_catalog.substr(v_text, v_i, 1);

        if v_ch ~ '[[:alnum:]]' then
          v_surface := v_surface || v_ch;
          v_i := v_i + 1;
          continue;
        end if;

        if v_ch in ('-', '''', '’') and v_i < v_len then
          v_next := pg_catalog.substr(v_text, v_i + 1, 1);
          if v_next ~ '[[:alnum:]]' then
            v_surface := v_surface || v_ch;
            v_i := v_i + 1;
            continue;
          end if;
        end if;

        exit;
      end loop;

      token_index := v_idx;
      token_type := 'word';
      surface := v_surface;
      normalized_token := pg_catalog.lower(v_surface);
      start_char := v_start - 1;
      end_char := v_i - 1;
      is_sentence_terminal_candidate := false;
      return next;
      continue;
    end if;

    if v_ch ~ '[[:punct:]]' then
      token_index := v_idx;
      token_type := 'punctuation';
      surface := v_ch;
      normalized_token := null;
      start_char := v_i - 1;
      end_char := v_i;
      is_sentence_terminal_candidate := v_ch in ('.', '?', '!', '…');
      v_i := v_i + 1;
      return next;
      continue;
    end if;

    token_index := v_idx;
    token_type := 'symbol';
    surface := v_ch;
    normalized_token := null;
    start_char := v_i - 1;
    end_char := v_i;
    is_sentence_terminal_candidate := false;
    v_i := v_i + 1;
    return next;
  end loop;
end;
$function$
