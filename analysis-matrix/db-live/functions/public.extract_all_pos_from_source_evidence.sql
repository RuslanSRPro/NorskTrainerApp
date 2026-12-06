-- live definition (pg_get_functiondef), overloads: 2

-- args: p_verification_evidence jsonb
CREATE OR REPLACE FUNCTION public.extract_all_pos_from_source_evidence(p_verification_evidence jsonb)
 RETURNS text[]
 LANGUAGE plpgsql
AS $function$
declare
  v_naob jsonb;
  v_preview text;
  v_segments text[];
  v_segment text;
  v_found text[] := array[]::text[];
begin
  if p_verification_evidence is null then
    return v_found;
  end if;

  v_naob := p_verification_evidence -> 'NAOB';
  if v_naob is null then
    return v_found;
  end if;

  v_preview := lower(coalesce(
    v_naob -> 'evidence' ->> 'raw_preview',
    v_naob ->> 'raw_preview'
  ));
  if v_preview is null then
    return v_found;
  end if;

  v_segments := string_to_array(v_preview, 'bokmål');

  foreach v_segment in array v_segments loop
    -- ФИКС: было `v_found := v_found || 'verb'` — `||` для пустого
    -- text[] слева иногда резолвится Postgres'ом как array||array
    -- (пытается распарсить правую часть как литерал массива "{...}"),
    -- а не как array||element (добавление одного элемента) — падает с
    -- "malformed array literal" на обычной строке без фигурных скобок.
    -- array_append() однозначен, такой неопределённости не даёт.
    if v_segment ~ '\\mverb\\M' and not ('verb' = any(v_found)) then
      v_found := array_append(v_found, 'verb');
    end if;
    if v_segment ~ '\\msubstantiv\\M' and not ('noun' = any(v_found)) then
      v_found := array_append(v_found, 'noun');
    end if;
    if v_segment ~ '\\madjektiv\\M' and not ('adjective' = any(v_found)) then
      v_found := array_append(v_found, 'adjective');
    end if;
    if v_segment ~ '\\madverb\\M' and not ('adverb' = any(v_found)) then
      v_found := array_append(v_found, 'adverb');
    end if;
  end loop;

  return v_found;
end;
$function$

-- args: p_verification_evidence jsonb, p_lemma text
CREATE OR REPLACE FUNCTION public.extract_all_pos_from_source_evidence(p_verification_evidence jsonb, p_lemma text)
 RETURNS text[]
 LANGUAGE plpgsql
AS $function$
declare
  v_naob jsonb;
  v_preview text;
  v_lemma_norm text;
  v_found text[] := array[]::text[];
begin
  if p_verification_evidence is null or p_lemma is null then
    return v_found;
  end if;

  v_naob := p_verification_evidence -> 'NAOB';
  if v_naob is null then
    return v_found;
  end if;

  v_preview := lower(coalesce(
    v_naob -> 'evidence' ->> 'raw_preview',
    v_naob ->> 'raw_preview'
  ));
  if v_preview is null then
    return v_found;
  end if;

  v_lemma_norm := lower(trim(p_lemma));
  if v_lemma_norm = '' then
    return v_found;
  end if;

  -- ФИКС (11.08.2026, найдено на живых данных "blå"): raw_preview —
  -- это страница РЕЗУЛЬТАТОВ ПОИСКА NAOB ("N treff"), может содержать
  -- статьи про СОВЕРШЕННО ДРУГИЕ леммы, случайно совпавшие по
  -- полнотекстовому поиску (для "blå" — "bla", "bla-bla",
  -- "blå-gul-blind" и т.д.). Прежняя версия сканировала весь текст
  -- страницы целиком, ловя POS-слова из чужих статей ("bla verb..."
  -- дало ложный verb для "blå"). Подтверждено на реальных данных
  -- (brun, sky), что NAOB стабильно пишет "<лемма> <POS>" впритык —
  -- ищем именно эту пару, привязанную к КОНКРЕТНОЙ лемме, а не любое
  -- упоминание POS-слова где угодно на странице.
  if v_preview ~ ('\\m' || v_lemma_norm || '\\s+verb\\M') then
    v_found := array_append(v_found, 'verb');
  end if;
  if v_preview ~ ('\\m' || v_lemma_norm || '\\s+substantiv\\M') then
    v_found := array_append(v_found, 'noun');
  end if;
  if v_preview ~ ('\\m' || v_lemma_norm || '\\s+adjektiv\\M') then
    v_found := array_append(v_found, 'adjective');
  end if;
  if v_preview ~ ('\\m' || v_lemma_norm || '\\s+adverb\\M') then
    v_found := array_append(v_found, 'adverb');
  end if;

  return v_found;
end;
$function$
