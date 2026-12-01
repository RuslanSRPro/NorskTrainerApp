SET lock_timeout='5s'; SET statement_timeout='30s';
CREATE TABLE IF NOT EXISTS private.d10_c120104_backup_v1(key text PRIMARY KEY,payload jsonb NOT NULL,created_at timestamptz NOT NULL DEFAULT now());
ALTER TABLE private.d10_c120104_backup_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.d10_c120104_backup_v1 FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE FUNCTION public.d10_is_reference_pos_v1(p_pos text)
RETURNS boolean LANGUAGE sql IMMUTABLE PARALLEL SAFE
SET search_path TO 'pg_catalog','public'
AS $fn$
 SELECT (regexp_split_to_array(lower(regexp_replace(btrim(coalesce(p_pos,'')),'[.:;,]+$','','g')),'[_[:space:]-]+'))[1]
 IN ('subjunction','subjunksjon','subj','conjunction','konjunksjon','konj',
 'preposition','preposisjon','prep','determiner','determinativ','det',
 'pronoun','pronomen','pron','numeral','tallord','number',
 'прийменник','займенник','сполучник','числівник');
$fn$;
DO $guard$ DECLARE d text; BEGIN
 d:=replace(pg_get_functiondef('public.dictionary_admission_decision(text,text,text,text,text)'::regprocedure),chr(13),'');
 IF d IS DISTINCT FROM $before$CREATE OR REPLACE FUNCTION public.dictionary_admission_decision(p_lemma text, p_surface_form text DEFAULT NULL::text, p_pos text DEFAULT NULL::text, p_match_type text DEFAULT 'token'::text, p_verification_tier text DEFAULT NULL::text)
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
  if length(v_lemma) < 2 then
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
$before$ THEN RAISE EXCEPTION 'C120104_FUNCTION_CHANGED: dictionary_admission_decision'; END IF;
 INSERT INTO private.d10_c120104_backup_v1(key,payload) VALUES('function:dictionary_admission_decision',jsonb_build_object('definition',d)) ON CONFLICT DO NOTHING;
 EXECUTE $new$CREATE OR REPLACE FUNCTION public.dictionary_admission_decision(p_lemma text, p_surface_form text DEFAULT NULL::text, p_pos text DEFAULT NULL::text, p_match_type text DEFAULT 'token'::text, p_verification_tier text DEFAULT NULL::text)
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
$new$;
END $guard$;
DO $guard$ DECLARE d text; BEGIN
 d:=replace(pg_get_functiondef('public.d10_admission_decision_v1(jsonb,text,text,text,text,text)'::regprocedure),chr(13),'');
 IF d IS DISTINCT FROM $before$CREATE OR REPLACE FUNCTION public.d10_admission_decision_v1(p_evidence jsonb, p_lemma text, p_surface_form text DEFAULT NULL::text, p_pos text DEFAULT NULL::text, p_match_type text DEFAULT 'token'::text, p_verification_tier text DEFAULT NULL::text)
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
$before$ THEN RAISE EXCEPTION 'C120104_FUNCTION_CHANGED: d10_admission_decision_v1'; END IF;
 INSERT INTO private.d10_c120104_backup_v1(key,payload) VALUES('function:d10_admission_decision_v1',jsonb_build_object('definition',d)) ON CONFLICT DO NOTHING;
 EXECUTE $new$CREATE OR REPLACE FUNCTION public.d10_admission_decision_v1(p_evidence jsonb, p_lemma text, p_surface_form text DEFAULT NULL::text, p_pos text DEFAULT NULL::text, p_match_type text DEFAULT 'token'::text, p_verification_tier text DEFAULT NULL::text)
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
$new$;
END $guard$;
DO $guard$ DECLARE d text; BEGIN
 d:=replace(pg_get_functiondef('public.d10_function_word_card_mark_v1()'::regprocedure),chr(13),'');
 IF d IS DISTINCT FROM $before$CREATE OR REPLACE FUNCTION public.d10_function_word_card_mark_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_reason text;
  v_base text := lower(split_part(btrim(coalesce(new.pos, '')), '_', 1));
  v_ev jsonb := coalesce(new.verification_evidence, '{}'::jsonb);
  v_confirmed boolean;
  v_other boolean;
begin
  select r.reason into v_reason
  from public.dictionary_admission_rules r
  where r.is_active = true and r.rule_type = 'function_word' and r.pos is null
    and r.normalized_value = lower(btrim(coalesce(new.lemma, '')))
  order by r.priority asc
  limit 1;

  if v_reason is null then
    return new;   -- not a function word: nothing changes
  end if;

  if v_base in ('noun', 'verb', 'adjective') then
    v_confirmed :=
      (    v_ev -> 'Ordbokene' ->> 'registered_entry' = 'true'
       and v_ev -> 'Ordbokene' -> 'evidence' ->> 'pos_match' = 'match')
      or ( v_ev -> 'NAOB' ->> 'registered_entry' = 'true'
       and v_ev -> 'NAOB' -> 'evidence' ->> 'pos_match' = 'match');
    select exists (
      select 1 from public.lexemes o
      where lower(btrim(o.lemma)) = lower(btrim(new.lemma)) and o.id is distinct from new.id
        and lower(split_part(btrim(coalesce(o.pos, '')), '_', 1)) not in ('noun', 'verb', 'adjective', 'expression', '', 'unknown')
    ) into v_other;
    if coalesce(v_confirmed, false) and coalesce(v_other, false) then
      -- an ordinary word that shares its spelling with a function word ("ved" = firewood): a learning card
      if coalesce(new.dictionary_exclusion_reason, '') like 'function_word%' then
        new.is_learning_lexeme := true;
        new.dictionary_exclusion_reason := null;
        if new.dictionary_status = 'excluded' then new.dictionary_status := 'active'; end if;
      end if;
      return new;
    end if;
    if coalesce(v_confirmed, false) then
      -- confirmed, but no function-word card of this lemma yet: unchanged (rule F1 - a text would resolve the
      -- function word to this card); the next analysis creates the function-word card, then this one is re-marked
      return new;
    end if;
  end if;

  -- the function-word card itself (or an unconfirmed lexical one): full processing, not for learning
  new.is_learning_lexeme := false;
  new.dictionary_exclusion_reason := v_reason;
  if new.dictionary_status = 'excluded' or new.dictionary_status is null then new.dictionary_status := 'active'; end if;
  return new;
end;
$function$
$before$ THEN RAISE EXCEPTION 'C120104_FUNCTION_CHANGED: d10_function_word_card_mark_v1'; END IF;
 INSERT INTO private.d10_c120104_backup_v1(key,payload) VALUES('function:d10_function_word_card_mark_v1',jsonb_build_object('definition',d)) ON CONFLICT DO NOTHING;
 EXECUTE $new$CREATE OR REPLACE FUNCTION public.d10_function_word_card_mark_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_reason text;
  v_base text := lower(split_part(btrim(coalesce(new.pos, '')), '_', 1));
  v_ev jsonb := coalesce(new.verification_evidence, '{}'::jsonb);
  v_confirmed boolean;
  v_other boolean;
begin
  -- C-1201-04: classification is by the card's own POS, never by spelling or a neighboring card.
  if public.d10_is_reference_pos_v1(new.pos) then
    new.is_learning_lexeme := false;
    if nullif(new.dictionary_exclusion_reason,'') is null
       or new.dictionary_exclusion_reason like 'function_word%' then
      new.dictionary_exclusion_reason := 'function_word_pos_reference';
    end if;
    return new;
  end if;
  select r.reason into v_reason
  from public.dictionary_admission_rules r
  where r.is_active = true and r.rule_type = 'function_word' and r.pos is null
    and r.normalized_value = lower(btrim(coalesce(new.lemma, '')))
  order by r.priority asc
  limit 1;

  if v_reason is null then
    return new;   -- not a function word: nothing changes
  end if;

  if v_base in ('noun', 'verb', 'adjective') then
    v_confirmed :=
      (    v_ev -> 'Ordbokene' ->> 'registered_entry' = 'true'
       and v_ev -> 'Ordbokene' -> 'evidence' ->> 'pos_match' = 'match')
      or ( v_ev -> 'NAOB' ->> 'registered_entry' = 'true'
       and v_ev -> 'NAOB' -> 'evidence' ->> 'pos_match' = 'match');
    select exists (
      select 1 from public.lexemes o
      where lower(btrim(o.lemma)) = lower(btrim(new.lemma)) and o.id is distinct from new.id
        and lower(split_part(btrim(coalesce(o.pos, '')), '_', 1)) not in ('noun', 'verb', 'adjective', 'expression', '', 'unknown')
    ) into v_other;
    if coalesce(v_confirmed, false) and coalesce(v_other, false) then
      -- an ordinary word that shares its spelling with a function word ("ved" = firewood): a learning card
      if coalesce(new.dictionary_exclusion_reason, '') like 'function_word%' then
        new.is_learning_lexeme := true;
        new.dictionary_exclusion_reason := null;
        if new.dictionary_status = 'excluded' then new.dictionary_status := 'active'; end if;
      end if;
      return new;
    end if;
    if coalesce(v_confirmed, false) then
      -- confirmed, but no function-word card of this lemma yet: unchanged (rule F1 - a text would resolve the
      -- function word to this card); the next analysis creates the function-word card, then this one is re-marked
      return new;
    end if;
  end if;

  -- the function-word card itself (or an unconfirmed lexical one): full processing, not for learning
  new.is_learning_lexeme := false;
  new.dictionary_exclusion_reason := v_reason;
  if new.dictionary_status = 'excluded' or new.dictionary_status is null then new.dictionary_status := 'active'; end if;
  return new;
end;
$function$
$new$;
END $guard$;
DO $guard$ DECLARE d text; BEGIN
 d:=replace(pg_get_functiondef('public.get_job_problem_items_v1(uuid)'::regprocedure),chr(13),'');
 IF d IS DISTINCT FROM $before$CREATE OR REPLACE FUNCTION public.get_job_problem_items_v1(p_job_id uuid)
 RETURNS TABLE(lemma text, kind text, reason text, detail text, lexeme_id uuid)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_owner uuid;
  v_ids uuid[];
  v_page uuid[];
  v_i integer;
BEGIN
  SELECT j.user_id INTO v_owner FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id;
  IF NOT FOUND THEN RETURN; END IF;
  -- SQL Editor (session postgres), the service role, or the owner of the job
  IF session_user NOT IN ('postgres', 'supabase_admin') AND auth.role() IS DISTINCT FROM 'service_role'
     AND v_owner IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'JOB_NOT_OWNED';
  END IF;

  CREATE TEMP TABLE IF NOT EXISTS d10_jp_items(item_id uuid, lemma text, kind text, card uuid, stage text, summary jsonb) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS d10_jp_out(lemma text, kind text, reason text, detail text, lexeme_id uuid) ON COMMIT DROP;
  TRUNCATE d10_jp_items; TRUNCATE d10_jp_out;

  INSERT INTO d10_jp_items
  SELECT i.id, coalesce(e.lemma, l.lemma, i.normalized_lemma),
    CASE WHEN i.expression_id IS NOT NULL OR l.pos = 'expression' THEN 'expression' ELSE 'word' END,
    coalesce(i.lexeme_id, e.lexeme_id), i.current_stage, coalesce(i.result_summary, '{}'::jsonb)
  FROM public.lexeme_processing_items i
  LEFT JOIN public.expression_catalog e ON e.id = i.expression_id
  LEFT JOIN public.lexemes l ON l.id = i.lexeme_id
  WHERE i.job_id = p_job_id;

  -- 1) stopped before the card became a learning card
  INSERT INTO d10_jp_out
  SELECT it.lemma, it.kind,
    CASE
      WHEN it.summary->>'admission_status' = 'pos_unverified' OR it.summary->>'admission_reason' LIKE '%POS%' THEN 'pos_unconfirmed'
      WHEN it.summary->>'admission_status' = 'not_found_anywhere' THEN 'not_found'
      ELSE 'not_confirmed' END,
    it.summary->>'admission_reason', it.card
  FROM d10_jp_items it WHERE it.stage = 'admission_gate';

  -- 1b) C-1113-18: an existing card linked by the grey path whose part of speech no dictionary confirms any more
  INSERT INTO d10_jp_out
  SELECT it.lemma, it.kind, 'pos_unconfirmed', 'POS_NOT_CONFIRMED_BY_FRESH_SOURCES', it.card
  FROM d10_jp_items it
  WHERE it.stage <> 'admission_gate' AND (it.summary->>'card_pos_not_confirmed') = 'true';

  -- 1c) C-1113-21: existing card not found in any source (turned grey) / card left as it was because a source failed
  INSERT INTO d10_jp_out
  SELECT it.lemma, it.kind,
    CASE WHEN (it.summary->>'card_not_found_anywhere') = 'true' THEN 'card_not_found' ELSE 'check_incomplete' END,
    CASE WHEN (it.summary->>'card_not_found_anywhere') = 'true' THEN 'CARD_NOT_FOUND_IN_ANY_SOURCE'
         ELSE 'SOURCE_CHECK_INCOMPLETE_CARD_KEPT' END,
    coalesce(it.card, CASE WHEN coalesce(it.summary->>'card_lexeme_id', '') ~ '^[0-9a-f-]{36}$'
                           THEN (it.summary->>'card_lexeme_id')::uuid END)
  FROM d10_jp_items it
  WHERE (it.summary->>'card_not_found_anywhere') = 'true' OR (it.summary->>'card_check_incomplete') = 'true';

  -- 1d) C-1113-22: R9 -> R8 (card hidden) / R8 -> R9 (card restored) in this job; R9 card whose article a guard
  -- now skips (card kept, for review)
  INSERT INTO d10_jp_out
  SELECT l.lemma, 'word',
    CASE WHEN k.state = 'hidden' AND k.job_id = p_job_id THEN 'r9_hidden' ELSE 'r9_restored' END,
    CASE WHEN k.state = 'hidden' AND k.job_id = p_job_id THEN 'R9_HIDDEN_SAME_FORMS_AS_MAIN_ARTICLE_' || k.article_id
         ELSE 'R9_RESTORED_OWN_FORMS_ARTICLE_' || k.article_id END,
    k.hidden_lexeme_id
  FROM private.d10_lexeme_merge_links_v1 k
  JOIN public.lexemes l ON l.id = k.hidden_lexeme_id
  WHERE (k.state = 'hidden' AND k.job_id = p_job_id) OR (k.state = 'restored' AND k.restored_job_id = p_job_id);
  INSERT INTO d10_jp_out
  SELECT ol.lemma, 'word', 'r9_review', 'R9_ARTICLE_SKIPPED_BY_GUARD_' || coalesce(d.evidence->>'reason', '') || '_' || d.article_id,
    ol.id
  FROM private.d10_homograph_article_decisions_v1 d
  JOIN private.authoritative_morphology_article_bindings_v2 ob ON ob.article_id = d.article_id AND ob.is_active
  JOIN public.lexemes ol ON ol.id = ob.lexeme_id AND coalesce(ol.homograph_key, '') <> ''
  JOIN public.lexemes m ON m.id = d.main_lexeme_id AND m.lemma = ol.lemma AND m.pos = ol.pos
  WHERE d.job_id = p_job_id AND d.decision = 'skipped';

  -- 2) enrichment steps that ended without a result
  INSERT INTO d10_jp_out
  SELECT it.lemma, it.kind,
    CASE
      -- C-1117-08: the main sense could not be chosen because of an unknown / unclassified Ordbokene label
      WHEN s.last_error LIKE '%label_block%' THEN 'ordbokene_label_unclassified'
      -- C-1117-27: no justified main sense / a sense outside the card's basis; the detail says what the AI named
      WHEN s.last_error ~ 'AI_MAIN_SENSE_UNDETERMINED|AI_SENSE_REF_UNKNOWN|AI_SENSE_AMBIGUOUS' THEN 'ai_main_sense_undetermined'
      -- C-1116-05: the review approved the translation, only the example part failed
      WHEN s.last_error LIKE '%AI_EXAMPLE_REVIEW_REJECTED%' AND s.last_error NOT LIKE '%AI_POS_SENSE_REVIEW_REJECTED%' THEN 'ai_example_rejected'
      WHEN s.outcome_code = 'ai_review_rejected' THEN 'ai_rejected'
      WHEN s.last_error LIKE '%AI_EXAMPLE_HIGHLIGHTS_INVALID%' THEN 'ai_example_highlight'
      WHEN s.last_error LIKE '%SELECTED_BM_ARTICLE_REQUIRED%' THEN 'no_unique_article'
      WHEN s.last_error LIKE '%AI_POS_SENSE_REVIEW_REJECTED%' THEN 'ai_rejected'
      ELSE 'enrichment_error' END,
    CASE WHEN nullif(rv.data#>>'{refusal,code}','') IS NOT NULL THEN
      jsonb_build_object('code',coalesce(rv.data->>'error',s.outcome_code),'refusal',rv.data->'refusal')::text
    ELSE
    s.chain || ': ' || coalesce(substring(s.last_error FROM '([A-Z][A-Z0-9_]{5,})'), s.outcome_code, s.status)
      -- C-1116-05: the reviewer's own words (C-1116-04 keeps them in the journal) instead of only the code
      || coalesce(' - ' || substring(s.last_error FROM 'review_reason\\?":\s*\\?"([^"\\]{1,250})'), '')
      -- C-1117-08: the label(s) that stood in the way of the main sense ("code@sense")
      || coalesce(' [' || substring(s.last_error FROM 'label_block\\?":\s*\\?"([^"\\]{1,250})') || ']', '')
      -- C-1117-27: what stood behind a main-sense refusal of the card (kept with its refusal, C-1117-25)
      || coalesce(' {' || diag.text || '}', '')
    END,
    it.card
  FROM private.d10_job_enrichment_item_state_v1 s
  JOIN d10_jp_items it ON it.item_id = s.item_id
  LEFT JOIN LATERAL (SELECT private.d10_ai_review_snapshot_v1(s.result_evidence,s.last_error) AS data) rv ON true
  LEFT JOIN LATERAL (
    SELECT concat_ws('; ',
        'named: ' || coalesce((SELECT string_agg(x, ', ') FROM jsonb_array_elements_text(d.v -> 'proposed_sense_refs') x), '-'),
        'previous: ' || coalesce(d.v ->> 'previous_main_sense',
          (d.v -> 'previous_main_sense_skipped' ->> 'ref') || ' (not used: ' || (d.v -> 'previous_main_sense_skipped' ->> 'reason') || ')', '-'),
        'allowed: ' || coalesce((SELECT string_agg(a, ', ') FROM (SELECT a FROM jsonb_array_elements_text(d.v -> 'allowed_refs') a LIMIT 8) aa), '-'),
        'default: ' || coalesce(d.v ->> 'default_main_sense', '-')) AS text
    FROM (SELECT coalesce(rv.data->'sense_diagnostic',
      (SELECT r.detail#>'{review,sense_diagnostic}' FROM private.d10_ai_review_rejections_v1 r
        WHERE r.lexeme_id=it.card AND r.job_id=p_job_id)) AS v) d
    WHERE s.last_error ~ 'AI_MAIN_SENSE_UNDETERMINED|AI_SENSE_REF_UNKNOWN|AI_SENSE_AMBIGUOUS'
  ) diag ON true
  WHERE s.job_id = p_job_id
    AND (s.status = 'failed' OR (s.status = 'no_data' AND (s.outcome_code = 'ai_review_rejected'
         OR s.last_error LIKE '%SELECTED_BM_ARTICLE_REQUIRED%' OR s.last_error LIKE '%AI_%')))
    -- C-1113-23: an AI rejection that a later step of this job made good (a translation written after the job
    -- started, e.g. by the completion auditor) is not a problem any more ("brenne av")
    AND NOT (s.status = 'no_data' AND EXISTS (
      SELECT 1 FROM public.lexeme_processing_items pi
      JOIN public.entity_translations t
        ON (pi.expression_id IS NOT NULL AND t.expression_id = pi.expression_id)
        OR (pi.expression_id IS NULL AND pi.lexeme_id IS NOT NULL AND t.lexeme_id = pi.lexeme_id)
      WHERE pi.id = s.item_id
        AND greatest(t.created_at, t.updated_at) >= (SELECT j.created_at FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id)));

  -- 3) the learning cards of the job as the app shows them now
  SELECT array_agg(DISTINCT it.card) INTO v_ids FROM d10_jp_items it
  JOIN public.lexemes l ON l.id = it.card
  WHERE it.stage <> 'admission_gate' AND l.is_learning_lexeme AND coalesce(l.dictionary_status, 'active') = 'active';
  IF v_ids IS NOT NULL THEN
    CREATE TEMP TABLE IF NOT EXISTS d10_jp_tr(lexeme_id uuid, language_code text) ON COMMIT DROP;
    CREATE TEMP TABLE IF NOT EXISTS d10_jp_ex(lexeme_id uuid, n bigint, example_text text, translation_uk text) ON COMMIT DROP;
    TRUNCATE d10_jp_tr; TRUNCATE d10_jp_ex;
    FOR v_i IN 0 .. (cardinality(v_ids) - 1) / 50 LOOP
      v_page := v_ids[v_i * 50 + 1 : v_i * 50 + 50];
      INSERT INTO d10_jp_tr SELECT t.lexeme_id, t.language_code
        FROM public.get_canonical_lexeme_translations_v1(v_page) t WHERE nullif(btrim(t.translation), '') IS NOT NULL;
      INSERT INTO d10_jp_ex SELECT x.lexeme_id, x.n, x.example_text, x.translation_uk
        FROM public.get_canonical_lexeme_examples_v1(v_page)
          WITH ORDINALITY AS x(lexeme_id, expression_id, id, example_text, translation_uk, source, cefr_level, enrichment_evidence, n);
    END LOOP;
    -- C-1201-02: all eligible NB examples, not only the chosen primary example.
    CREATE TEMP TABLE IF NOT EXISTS d10_jp_missing_examples(lexeme_id uuid,id uuid,example_text text,source text,sense_class text,is_reserve boolean) ON COMMIT DROP;
    TRUNCATE d10_jp_missing_examples;
    FOR v_i IN 0 .. (cardinality(v_ids)-1)/50 LOOP
      v_page:=v_ids[v_i*50+1:v_i*50+50];
      -- C-1201-02 v3: one sentence is one missing example, independently of source duplicates.
      WITH candidates AS MATERIALIZED (
        SELECT x.*,lower(regexp_replace(btrim(x.example_text),'\s+',' ','g')) normalized_text
        FROM private.d10_card_example_candidates_v1(v_page) x
      )
      INSERT INTO d10_jp_missing_examples
      SELECT DISTINCT ON (x.lexeme_id,x.normalized_text)
        x.lexeme_id,x.id,x.example_text,x.source,x.sense_class,
        (EXISTS(SELECT 1 FROM candidates main WHERE main.lexeme_id=x.lexeme_id AND main.translated AND main.display_priority IN(0,1))
          AND NOT(coalesce(x.enrichment_evidence,'{}') ? 'ai_translation_rejected')) AS is_reserve
      FROM candidates x
      WHERE x.display_priority IS NOT NULL AND NOT x.translated
        AND NOT EXISTS(SELECT 1 FROM candidates accepted WHERE accepted.lexeme_id=x.lexeme_id
          AND accepted.translated AND accepted.display_priority IN (0,1)
          AND accepted.normalized_text=x.normalized_text)
      ORDER BY x.lexeme_id,x.normalized_text,
        CASE x.source WHEN 'lexin' THEN 0 WHEN 'ordbokene' THEN 1 ELSE 2 END,x.id;
    END LOOP;
    -- C-1201-03: one accepted main example makes untouched extras reserves, not failed translations.
    INSERT INTO d10_jp_out
    SELECT DISTINCT ON (x.lexeme_id) it.lemma,it.kind,'example_reserve',NULL,x.lexeme_id
    FROM d10_jp_missing_examples x JOIN d10_jp_items it ON it.card=x.lexeme_id
    WHERE x.is_reserve ORDER BY x.lexeme_id,it.item_id;
    INSERT INTO d10_jp_out
    SELECT DISTINCT ON (c.id, r.reason) coalesce(it.lemma, l.lemma), CASE WHEN l.pos = 'expression' THEN 'expression' ELSE 'word' END,
      r.reason, NULL, c.id
    FROM unnest(v_ids) AS c(id)
    JOIN public.lexemes l ON l.id = c.id
    LEFT JOIN d10_jp_items it ON it.card = c.id
    CROSS JOIN LATERAL (
      SELECT 'no_translation' AS reason WHERE NOT EXISTS (SELECT 1 FROM d10_jp_tr t WHERE t.lexeme_id = c.id AND t.language_code = 'uk')
      UNION ALL SELECT 'no_translation_en' WHERE NOT EXISTS (SELECT 1 FROM d10_jp_tr t WHERE t.lexeme_id = c.id AND t.language_code = 'en')
      UNION ALL SELECT 'no_example' WHERE NOT EXISTS (SELECT 1 FROM d10_jp_ex x WHERE x.lexeme_id = c.id AND nullif(btrim(x.example_text), '') IS NOT NULL)
      UNION ALL SELECT 'example_no_translation' WHERE EXISTS (
        SELECT 1 FROM d10_jp_missing_examples x WHERE x.lexeme_id=c.id AND NOT x.is_reserve)
    ) r;
  END IF;

  -- C-1201-02: promoted is not the same as published; never hide a missing expression card.
  INSERT INTO d10_jp_out
  SELECT DISTINCT it.lemma,'expression','expression_card_unpublished',
    'Confirmed expression has no active linked card',it.card
  FROM d10_jp_items it LEFT JOIN public.lexemes l ON l.id=it.card
  WHERE it.kind='expression' AND it.summary->>'promotion_status'='expression_promoted'
    AND (l.id IS NULL OR l.pos<>'expression' OR NOT l.is_learning_lexeme OR coalesce(l.dictionary_status,'active')<>'active');
  IF to_regclass('pg_temp.d10_jp_missing_examples') IS NOT NULL THEN
    UPDATE d10_jp_out o SET detail=jsonb_build_object('missing_count',x.n,'examples',x.examples,
      'status',CASE WHEN x.is_reserve THEN 'not_needed_primary_accepted' ELSE 'needs_review' END,
      'policy','one_translated_example')::text
    FROM (SELECT m.lexeme_id,m.is_reserve,count(*) n,jsonb_agg(jsonb_build_object('id',m.id,'example_nb',m.example_text,'source',m.source,'sense_class',m.sense_class) ORDER BY m.id) examples
      FROM d10_jp_missing_examples m GROUP BY m.lexeme_id,m.is_reserve) x
    WHERE o.reason=CASE WHEN x.is_reserve THEN 'example_reserve' ELSE 'example_no_translation' END AND o.lexeme_id=x.lexeme_id;
  END IF;

  -- C-1114-09: synonyms of stage 2 that were not processed in this job (parked for the next analysis) or that the
  -- resolver could not find
  INSERT INTO d10_jp_out
  SELECT c.target_text, CASE WHEN c.target_kind = 'expression' THEN 'expression' ELSE 'word' END,
    'synonym_unfinished', c.verification_evidence->>'stage2_unfinished_reason', NULL::uuid
  FROM public.synonym_candidate_queue c
  WHERE c.verification_evidence->>'stage2_unfinished' = p_job_id::text AND c.dispatch_status = 'awaiting_parent';
  INSERT INTO d10_jp_out
  SELECT c.target_text, CASE WHEN c.target_kind = 'expression' THEN 'expression' ELSE 'word' END,
    'synonym_not_found', c.verification_evidence->'stage_a'->>'reason', NULL::uuid
  FROM public.synonym_candidate_queue c
  WHERE c.source_job_id = p_job_id AND c.dispatch_status = 'not_dispatchable' AND c.stage1_status = 'needs_manual_review'
    AND c.verification_evidence ?| ARRAY['stage2_job', 'stage2_unfinished'];

  -- C-1117-03 (agreed 17.11.2026): the AI saw only part of the senses of a card (the list is limited for the request
  -- size) - not a silent cut: the card is listed with how many senses were shown of how many. Only translations
  -- written in this job (the review context keeps senses_truncated).
  INSERT INTO d10_jp_out
  SELECT DISTINCT it.lemma, it.kind, 'senses_truncated',
    (t.enrichment_evidence -> 'review' -> 'approved_proposal' -> 'context' -> 'senses_truncated')::text,
    CASE WHEN pi.expression_id IS NULL THEN it.card END
  FROM d10_jp_items it
  JOIN public.lexeme_processing_items pi ON pi.id = it.item_id
  JOIN public.entity_translations t
    ON (pi.expression_id IS NOT NULL AND t.expression_id = pi.expression_id)
    OR (pi.expression_id IS NULL AND it.card IS NOT NULL AND t.lexeme_id = it.card)
  WHERE t.enrichment_evidence -> 'review' -> 'approved_proposal' -> 'context' ? 'senses_truncated'
    AND greatest(t.created_at, t.updated_at) >= (SELECT j.created_at FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id);

  -- C-1117-07 (agreed 17.11.2026): an Ordbokene label unknown to the concept snapshot or not classified - the
  -- explanation is kept, the sense is not chosen automatically; listed so the snapshot can be completed. Only
  -- translations written in this job (the review context keeps ordbokene_labels_undecided).
  INSERT INTO d10_jp_out
  SELECT DISTINCT it.lemma, it.kind, 'ordbokene_label_unclassified',
    (t.enrichment_evidence -> 'review' -> 'approved_proposal' -> 'context' -> 'ordbokene_labels_undecided')::text,
    CASE WHEN pi.expression_id IS NULL THEN it.card END
  FROM d10_jp_items it
  JOIN public.lexeme_processing_items pi ON pi.id = it.item_id
  JOIN public.entity_translations t
    ON (pi.expression_id IS NOT NULL AND t.expression_id = pi.expression_id)
    OR (pi.expression_id IS NULL AND it.card IS NOT NULL AND t.lexeme_id = it.card)
  WHERE t.enrichment_evidence -> 'review' -> 'approved_proposal' -> 'context' ? 'ordbokene_labels_undecided'
    AND greatest(t.created_at, t.updated_at) >= (SELECT j.created_at FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id);


  -- C-1121-15 highlight_pending: approved text remains usable.
  INSERT INTO d10_jp_out
  SELECT DISTINCT it.lemma,it.kind,'highlight_pending',
    'Example and translation accepted; highlights await repair',
    CASE WHEN pi.expression_id IS NULL THEN it.card END
  FROM d10_jp_items it
  JOIN public.lexeme_processing_items pi ON pi.id=it.item_id
  JOIN public.entity_examples e ON
    (pi.expression_id IS NOT NULL AND e.expression_id=pi.expression_id)
    OR (pi.expression_id IS NULL AND e.lexeme_id=it.card)
  WHERE e.enrichment_evidence#>>'{review,highlight_review,status}'='pending'
    AND e.enrichment_evidence#>>'{review,status}'='accepted'
    AND greatest(e.created_at,e.updated_at)>=(SELECT j.created_at FROM public.lexeme_processing_jobs j WHERE j.id=p_job_id);


  -- C-1123-30 pos_unconfirmed fold: one row per grey card whose part of speech is not confirmed; its consequences
  -- are listed in the detail instead of separate rows
  WITH gone AS (
    DELETE FROM d10_jp_out o
    WHERE o.lexeme_id IS NOT NULL
      AND EXISTS (SELECT 1 FROM d10_jp_out p WHERE p.reason = 'pos_unconfirmed' AND p.lexeme_id = o.lexeme_id)
      AND (o.reason IN ('no_translation', 'no_translation_en', 'no_example', 'example_no_translation')
           OR (o.reason IN ('ai_rejected', 'no_unique_article', 'enrichment_error')
               AND coalesce(o.detail, '') ~ 'SELECTED_BM_ARTICLE_REQUIRED|POS_SCOPED_SOURCE_MISSING'))
    RETURNING o.lexeme_id, o.reason)
  UPDATE d10_jp_out p SET detail = coalesce(p.detail, '') || ' | also: ' || g.list
  FROM (SELECT gg.lexeme_id, string_agg(DISTINCT gg.reason, ', ' ORDER BY gg.reason) list FROM gone gg GROUP BY gg.lexeme_id) g
  WHERE p.reason = 'pos_unconfirmed' AND p.lexeme_id = g.lexeme_id;

  -- C-1201-03: an explicit empty-answer refusal is the root; missing fields stay in its detail.
  WITH roots AS (
    SELECT DISTINCT o.lexeme_id FROM d10_jp_out o
    WHERE o.reason='ai_rejected' AND o.lexeme_id IS NOT NULL
      AND o.detail LIKE '{%'
      AND private.d10_report_json_v1(o.detail)->>'code'='AI_NO_TRANSLATION_RETURNED'
      AND nullif(private.d10_report_json_v1(o.detail)#>>'{refusal,code}','') IS NOT NULL
  ), missing AS (
    DELETE FROM d10_jp_out o USING roots r WHERE o.lexeme_id=r.lexeme_id
      AND o.reason IN('no_translation','no_translation_en','no_example') RETURNING o.lexeme_id,o.reason
  )
  UPDATE d10_jp_out o SET detail=(private.d10_report_json_v1(o.detail)||jsonb_build_object('missing_fields',m.fields))::text
  FROM (SELECT q.lexeme_id,jsonb_agg(DISTINCT q.reason) fields FROM missing q GROUP BY q.lexeme_id) m
  WHERE o.lexeme_id=m.lexeme_id AND o.reason='ai_rejected' AND o.detail LIKE '{%';

  RETURN QUERY SELECT DISTINCT o.lemma, o.kind, o.reason, o.detail, o.lexeme_id FROM d10_jp_out o
    ORDER BY o.reason, o.lemma;
END;
$function$
$before$ THEN RAISE EXCEPTION 'C120104_FUNCTION_CHANGED: get_job_problem_items_v1'; END IF;
 INSERT INTO private.d10_c120104_backup_v1(key,payload) VALUES('function:get_job_problem_items_v1',jsonb_build_object('definition',d)) ON CONFLICT DO NOTHING;
 EXECUTE $new$CREATE OR REPLACE FUNCTION public.get_job_problem_items_v1(p_job_id uuid)
 RETURNS TABLE(lemma text, kind text, reason text, detail text, lexeme_id uuid)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_owner uuid;
  v_ids uuid[];
  v_page uuid[];
  v_i integer;
BEGIN
  SELECT j.user_id INTO v_owner FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id;
  IF NOT FOUND THEN RETURN; END IF;
  -- SQL Editor (session postgres), the service role, or the owner of the job
  IF session_user NOT IN ('postgres', 'supabase_admin') AND auth.role() IS DISTINCT FROM 'service_role'
     AND v_owner IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'JOB_NOT_OWNED';
  END IF;

  CREATE TEMP TABLE IF NOT EXISTS d10_jp_items(item_id uuid, lemma text, kind text, card uuid, stage text, summary jsonb) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS d10_jp_out(lemma text, kind text, reason text, detail text, lexeme_id uuid) ON COMMIT DROP;
  TRUNCATE d10_jp_items; TRUNCATE d10_jp_out;

  INSERT INTO d10_jp_items
  SELECT i.id, coalesce(e.lemma, l.lemma, i.normalized_lemma),
    CASE WHEN i.expression_id IS NOT NULL OR l.pos = 'expression' THEN 'expression' ELSE 'word' END,
    coalesce(i.lexeme_id, e.lexeme_id), i.current_stage, coalesce(i.result_summary, '{}'::jsonb)
  FROM public.lexeme_processing_items i
  LEFT JOIN public.expression_catalog e ON e.id = i.expression_id
  LEFT JOIN public.lexemes l ON l.id = i.lexeme_id
  WHERE i.job_id = p_job_id;

  -- 1) stopped before the card became a learning card
  INSERT INTO d10_jp_out
  SELECT it.lemma, it.kind,
    CASE
      WHEN it.summary->>'admission_status' = 'pos_unverified' OR it.summary->>'admission_reason' LIKE '%POS%' THEN 'pos_unconfirmed'
      WHEN it.summary->>'admission_status' = 'not_found_anywhere' THEN 'not_found'
      ELSE 'not_confirmed' END,
    it.summary->>'admission_reason', it.card
  FROM d10_jp_items it WHERE it.stage = 'admission_gate';

  -- 1b) C-1113-18: an existing card linked by the grey path whose part of speech no dictionary confirms any more
  INSERT INTO d10_jp_out
  SELECT it.lemma, it.kind, 'pos_unconfirmed', 'POS_NOT_CONFIRMED_BY_FRESH_SOURCES', it.card
  FROM d10_jp_items it
  WHERE it.stage <> 'admission_gate' AND (it.summary->>'card_pos_not_confirmed') = 'true';

  -- 1c) C-1113-21: existing card not found in any source (turned grey) / card left as it was because a source failed
  INSERT INTO d10_jp_out
  SELECT it.lemma, it.kind,
    CASE WHEN (it.summary->>'card_not_found_anywhere') = 'true' THEN 'card_not_found' ELSE 'check_incomplete' END,
    CASE WHEN (it.summary->>'card_not_found_anywhere') = 'true' THEN 'CARD_NOT_FOUND_IN_ANY_SOURCE'
         ELSE 'SOURCE_CHECK_INCOMPLETE_CARD_KEPT' END,
    coalesce(it.card, CASE WHEN coalesce(it.summary->>'card_lexeme_id', '') ~ '^[0-9a-f-]{36}$'
                           THEN (it.summary->>'card_lexeme_id')::uuid END)
  FROM d10_jp_items it
  WHERE (it.summary->>'card_not_found_anywhere') = 'true' OR (it.summary->>'card_check_incomplete') = 'true';

  -- 1d) C-1113-22: R9 -> R8 (card hidden) / R8 -> R9 (card restored) in this job; R9 card whose article a guard
  -- now skips (card kept, for review)
  INSERT INTO d10_jp_out
  SELECT l.lemma, 'word',
    CASE WHEN k.state = 'hidden' AND k.job_id = p_job_id THEN 'r9_hidden' ELSE 'r9_restored' END,
    CASE WHEN k.state = 'hidden' AND k.job_id = p_job_id THEN 'R9_HIDDEN_SAME_FORMS_AS_MAIN_ARTICLE_' || k.article_id
         ELSE 'R9_RESTORED_OWN_FORMS_ARTICLE_' || k.article_id END,
    k.hidden_lexeme_id
  FROM private.d10_lexeme_merge_links_v1 k
  JOIN public.lexemes l ON l.id = k.hidden_lexeme_id
  WHERE (k.state = 'hidden' AND k.job_id = p_job_id) OR (k.state = 'restored' AND k.restored_job_id = p_job_id);
  INSERT INTO d10_jp_out
  SELECT ol.lemma, 'word', 'r9_review', 'R9_ARTICLE_SKIPPED_BY_GUARD_' || coalesce(d.evidence->>'reason', '') || '_' || d.article_id,
    ol.id
  FROM private.d10_homograph_article_decisions_v1 d
  JOIN private.authoritative_morphology_article_bindings_v2 ob ON ob.article_id = d.article_id AND ob.is_active
  JOIN public.lexemes ol ON ol.id = ob.lexeme_id AND coalesce(ol.homograph_key, '') <> ''
  JOIN public.lexemes m ON m.id = d.main_lexeme_id AND m.lemma = ol.lemma AND m.pos = ol.pos
  WHERE d.job_id = p_job_id AND d.decision = 'skipped';

  -- 2) enrichment steps that ended without a result
  INSERT INTO d10_jp_out
  SELECT it.lemma, it.kind,
    CASE
      -- C-1117-08: the main sense could not be chosen because of an unknown / unclassified Ordbokene label
      WHEN s.last_error LIKE '%label_block%' THEN 'ordbokene_label_unclassified'
      -- C-1117-27: no justified main sense / a sense outside the card's basis; the detail says what the AI named
      WHEN s.last_error ~ 'AI_MAIN_SENSE_UNDETERMINED|AI_SENSE_REF_UNKNOWN|AI_SENSE_AMBIGUOUS' THEN 'ai_main_sense_undetermined'
      -- C-1116-05: the review approved the translation, only the example part failed
      WHEN s.last_error LIKE '%AI_EXAMPLE_REVIEW_REJECTED%' AND s.last_error NOT LIKE '%AI_POS_SENSE_REVIEW_REJECTED%' THEN 'ai_example_rejected'
      WHEN s.outcome_code = 'ai_review_rejected' THEN 'ai_rejected'
      WHEN s.last_error LIKE '%AI_EXAMPLE_HIGHLIGHTS_INVALID%' THEN 'ai_example_highlight'
      WHEN s.last_error LIKE '%SELECTED_BM_ARTICLE_REQUIRED%' THEN 'no_unique_article'
      WHEN s.last_error LIKE '%AI_POS_SENSE_REVIEW_REJECTED%' THEN 'ai_rejected'
      ELSE 'enrichment_error' END,
    CASE WHEN nullif(rv.data#>>'{refusal,code}','') IS NOT NULL THEN
      jsonb_build_object('code',coalesce(rv.data->>'error',s.outcome_code),'refusal',rv.data->'refusal')::text
    ELSE
    s.chain || ': ' || coalesce(substring(s.last_error FROM '([A-Z][A-Z0-9_]{5,})'), s.outcome_code, s.status)
      -- C-1116-05: the reviewer's own words (C-1116-04 keeps them in the journal) instead of only the code
      || coalesce(' - ' || substring(s.last_error FROM 'review_reason\\?":\s*\\?"([^"\\]{1,250})'), '')
      -- C-1117-08: the label(s) that stood in the way of the main sense ("code@sense")
      || coalesce(' [' || substring(s.last_error FROM 'label_block\\?":\s*\\?"([^"\\]{1,250})') || ']', '')
      -- C-1117-27: what stood behind a main-sense refusal of the card (kept with its refusal, C-1117-25)
      || coalesce(' {' || diag.text || '}', '')
    END,
    it.card
  FROM private.d10_job_enrichment_item_state_v1 s
  JOIN d10_jp_items it ON it.item_id = s.item_id
  LEFT JOIN LATERAL (SELECT private.d10_ai_review_snapshot_v1(s.result_evidence,s.last_error) AS data) rv ON true
  LEFT JOIN LATERAL (
    SELECT concat_ws('; ',
        'named: ' || coalesce((SELECT string_agg(x, ', ') FROM jsonb_array_elements_text(d.v -> 'proposed_sense_refs') x), '-'),
        'previous: ' || coalesce(d.v ->> 'previous_main_sense',
          (d.v -> 'previous_main_sense_skipped' ->> 'ref') || ' (not used: ' || (d.v -> 'previous_main_sense_skipped' ->> 'reason') || ')', '-'),
        'allowed: ' || coalesce((SELECT string_agg(a, ', ') FROM (SELECT a FROM jsonb_array_elements_text(d.v -> 'allowed_refs') a LIMIT 8) aa), '-'),
        'default: ' || coalesce(d.v ->> 'default_main_sense', '-')) AS text
    FROM (SELECT coalesce(rv.data->'sense_diagnostic',
      (SELECT r.detail#>'{review,sense_diagnostic}' FROM private.d10_ai_review_rejections_v1 r
        WHERE r.lexeme_id=it.card AND r.job_id=p_job_id)) AS v) d
    WHERE s.last_error ~ 'AI_MAIN_SENSE_UNDETERMINED|AI_SENSE_REF_UNKNOWN|AI_SENSE_AMBIGUOUS'
  ) diag ON true
  WHERE s.job_id = p_job_id
    AND (s.status = 'failed' OR (s.status = 'no_data' AND (s.outcome_code = 'ai_review_rejected'
         OR s.last_error LIKE '%SELECTED_BM_ARTICLE_REQUIRED%' OR s.last_error LIKE '%AI_%')))
    -- C-1113-23: an AI rejection that a later step of this job made good (a translation written after the job
    -- started, e.g. by the completion auditor) is not a problem any more ("brenne av")
    AND NOT (s.status = 'no_data' AND EXISTS (
      SELECT 1 FROM public.lexeme_processing_items pi
      JOIN public.entity_translations t
        ON (pi.expression_id IS NOT NULL AND t.expression_id = pi.expression_id)
        OR (pi.expression_id IS NULL AND pi.lexeme_id IS NOT NULL AND t.lexeme_id = pi.lexeme_id)
      WHERE pi.id = s.item_id
        AND greatest(t.created_at, t.updated_at) >= (SELECT j.created_at FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id)));

  -- 3) the learning cards of the job as the app shows them now
  SELECT array_agg(DISTINCT it.card) INTO v_ids FROM d10_jp_items it
  JOIN public.lexemes l ON l.id = it.card
  WHERE it.stage <> 'admission_gate' AND l.is_learning_lexeme AND coalesce(l.dictionary_status, 'active') = 'active';
  IF v_ids IS NOT NULL THEN
    CREATE TEMP TABLE IF NOT EXISTS d10_jp_tr(lexeme_id uuid, language_code text) ON COMMIT DROP;
    CREATE TEMP TABLE IF NOT EXISTS d10_jp_ex(lexeme_id uuid, n bigint, example_text text, translation_uk text) ON COMMIT DROP;
    TRUNCATE d10_jp_tr; TRUNCATE d10_jp_ex;
    FOR v_i IN 0 .. (cardinality(v_ids) - 1) / 50 LOOP
      v_page := v_ids[v_i * 50 + 1 : v_i * 50 + 50];
      INSERT INTO d10_jp_tr SELECT t.lexeme_id, t.language_code
        FROM public.get_canonical_lexeme_translations_v1(v_page) t WHERE nullif(btrim(t.translation), '') IS NOT NULL;
      INSERT INTO d10_jp_ex SELECT x.lexeme_id, x.n, x.example_text, x.translation_uk
        FROM public.get_canonical_lexeme_examples_v1(v_page)
          WITH ORDINALITY AS x(lexeme_id, expression_id, id, example_text, translation_uk, source, cefr_level, enrichment_evidence, n);
    END LOOP;
    -- C-1201-02: all eligible NB examples, not only the chosen primary example.
    CREATE TEMP TABLE IF NOT EXISTS d10_jp_missing_examples(lexeme_id uuid,id uuid,example_text text,source text,sense_class text,is_reserve boolean) ON COMMIT DROP;
    TRUNCATE d10_jp_missing_examples;
    FOR v_i IN 0 .. (cardinality(v_ids)-1)/50 LOOP
      v_page:=v_ids[v_i*50+1:v_i*50+50];
      -- C-1201-02 v3: one sentence is one missing example, independently of source duplicates.
      WITH candidates AS MATERIALIZED (
        SELECT x.*,lower(regexp_replace(btrim(x.example_text),'\s+',' ','g')) normalized_text
        FROM private.d10_card_example_candidates_v1(v_page) x
      )
      INSERT INTO d10_jp_missing_examples
      SELECT DISTINCT ON (x.lexeme_id,x.normalized_text)
        x.lexeme_id,x.id,x.example_text,x.source,x.sense_class,
        (EXISTS(SELECT 1 FROM candidates main WHERE main.lexeme_id=x.lexeme_id AND main.translated AND main.display_priority IN(0,1))) AS is_reserve
      FROM candidates x
      WHERE x.display_priority IS NOT NULL AND NOT x.translated
        AND NOT EXISTS(SELECT 1 FROM candidates accepted WHERE accepted.lexeme_id=x.lexeme_id
          AND accepted.translated AND accepted.display_priority IN (0,1)
          AND accepted.normalized_text=x.normalized_text)
      ORDER BY x.lexeme_id,x.normalized_text,
        CASE x.source WHEN 'lexin' THEN 0 WHEN 'ordbokene' THEN 1 ELSE 2 END,x.id;
    END LOOP;
    -- C-1201-03: one accepted main example makes extras reserves independently of attempted order; rejection evidence is retained.
    INSERT INTO d10_jp_out
    SELECT DISTINCT ON (x.lexeme_id) it.lemma,it.kind,'example_reserve',NULL,x.lexeme_id
    FROM d10_jp_missing_examples x JOIN d10_jp_items it ON it.card=x.lexeme_id
    WHERE x.is_reserve ORDER BY x.lexeme_id,it.item_id;
    INSERT INTO d10_jp_out
    SELECT DISTINCT ON (c.id, r.reason) coalesce(it.lemma, l.lemma), CASE WHEN l.pos = 'expression' THEN 'expression' ELSE 'word' END,
      r.reason, NULL, c.id
    FROM unnest(v_ids) AS c(id)
    JOIN public.lexemes l ON l.id = c.id
    LEFT JOIN d10_jp_items it ON it.card = c.id
    CROSS JOIN LATERAL (
      SELECT 'no_translation' AS reason WHERE NOT EXISTS (SELECT 1 FROM d10_jp_tr t WHERE t.lexeme_id = c.id AND t.language_code = 'uk')
      UNION ALL SELECT 'no_translation_en' WHERE NOT EXISTS (SELECT 1 FROM d10_jp_tr t WHERE t.lexeme_id = c.id AND t.language_code = 'en')
      UNION ALL SELECT 'no_example' WHERE NOT EXISTS (SELECT 1 FROM d10_jp_ex x WHERE x.lexeme_id = c.id AND nullif(btrim(x.example_text), '') IS NOT NULL)
      UNION ALL SELECT 'example_no_translation' WHERE EXISTS (
        SELECT 1 FROM d10_jp_missing_examples x WHERE x.lexeme_id=c.id AND NOT x.is_reserve)
    ) r;
  END IF;

  -- C-1201-02: promoted is not the same as published; never hide a missing expression card.
  INSERT INTO d10_jp_out
  SELECT DISTINCT it.lemma,'expression','expression_card_unpublished',
    'Confirmed expression has no active linked card',it.card
  FROM d10_jp_items it LEFT JOIN public.lexemes l ON l.id=it.card
  WHERE it.kind='expression' AND it.summary->>'promotion_status'='expression_promoted'
    AND (l.id IS NULL OR l.pos<>'expression' OR NOT l.is_learning_lexeme OR coalesce(l.dictionary_status,'active')<>'active');
  IF to_regclass('pg_temp.d10_jp_missing_examples') IS NOT NULL THEN
    UPDATE d10_jp_out o SET detail=jsonb_build_object('missing_count',x.n,'examples',x.examples,
      'status',CASE WHEN x.is_reserve THEN 'not_needed_primary_accepted' ELSE 'needs_review' END,
      'policy','one_translated_example')::text
    FROM (SELECT m.lexeme_id,m.is_reserve,count(*) n,jsonb_agg(jsonb_build_object('id',m.id,'example_nb',m.example_text,'source',m.source,'sense_class',m.sense_class,'rejection',(SELECT e.enrichment_evidence->'ai_translation_rejected' FROM public.entity_examples e WHERE e.id=m.id)) ORDER BY m.id) examples
      FROM d10_jp_missing_examples m GROUP BY m.lexeme_id,m.is_reserve) x
    WHERE o.reason=CASE WHEN x.is_reserve THEN 'example_reserve' ELSE 'example_no_translation' END AND o.lexeme_id=x.lexeme_id;
  END IF;

  -- C-1114-09: synonyms of stage 2 that were not processed in this job (parked for the next analysis) or that the
  -- resolver could not find
  INSERT INTO d10_jp_out
  SELECT c.target_text, CASE WHEN c.target_kind = 'expression' THEN 'expression' ELSE 'word' END,
    'synonym_unfinished', c.verification_evidence->>'stage2_unfinished_reason', NULL::uuid
  FROM public.synonym_candidate_queue c
  WHERE c.verification_evidence->>'stage2_unfinished' = p_job_id::text AND c.dispatch_status = 'awaiting_parent';
  INSERT INTO d10_jp_out
  SELECT c.target_text, CASE WHEN c.target_kind = 'expression' THEN 'expression' ELSE 'word' END,
    'synonym_not_found', c.verification_evidence->'stage_a'->>'reason', NULL::uuid
  FROM public.synonym_candidate_queue c
  WHERE c.source_job_id = p_job_id AND c.dispatch_status = 'not_dispatchable' AND c.stage1_status = 'needs_manual_review'
    AND c.verification_evidence ?| ARRAY['stage2_job', 'stage2_unfinished'];

  -- C-1117-03 (agreed 17.11.2026): the AI saw only part of the senses of a card (the list is limited for the request
  -- size) - not a silent cut: the card is listed with how many senses were shown of how many. Only translations
  -- written in this job (the review context keeps senses_truncated).
  INSERT INTO d10_jp_out
  SELECT DISTINCT it.lemma, it.kind, 'senses_truncated',
    (t.enrichment_evidence -> 'review' -> 'approved_proposal' -> 'context' -> 'senses_truncated')::text,
    CASE WHEN pi.expression_id IS NULL THEN it.card END
  FROM d10_jp_items it
  JOIN public.lexeme_processing_items pi ON pi.id = it.item_id
  JOIN public.entity_translations t
    ON (pi.expression_id IS NOT NULL AND t.expression_id = pi.expression_id)
    OR (pi.expression_id IS NULL AND it.card IS NOT NULL AND t.lexeme_id = it.card)
  WHERE t.enrichment_evidence -> 'review' -> 'approved_proposal' -> 'context' ? 'senses_truncated'
    AND greatest(t.created_at, t.updated_at) >= (SELECT j.created_at FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id);

  -- C-1117-07 (agreed 17.11.2026): an Ordbokene label unknown to the concept snapshot or not classified - the
  -- explanation is kept, the sense is not chosen automatically; listed so the snapshot can be completed. Only
  -- translations written in this job (the review context keeps ordbokene_labels_undecided).
  INSERT INTO d10_jp_out
  SELECT DISTINCT it.lemma, it.kind, 'ordbokene_label_unclassified',
    (t.enrichment_evidence -> 'review' -> 'approved_proposal' -> 'context' -> 'ordbokene_labels_undecided')::text,
    CASE WHEN pi.expression_id IS NULL THEN it.card END
  FROM d10_jp_items it
  JOIN public.lexeme_processing_items pi ON pi.id = it.item_id
  JOIN public.entity_translations t
    ON (pi.expression_id IS NOT NULL AND t.expression_id = pi.expression_id)
    OR (pi.expression_id IS NULL AND it.card IS NOT NULL AND t.lexeme_id = it.card)
  WHERE t.enrichment_evidence -> 'review' -> 'approved_proposal' -> 'context' ? 'ordbokene_labels_undecided'
    AND greatest(t.created_at, t.updated_at) >= (SELECT j.created_at FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id);


  -- C-1121-15 highlight_pending: approved text remains usable.
  INSERT INTO d10_jp_out
  SELECT DISTINCT it.lemma,it.kind,'highlight_pending',
    'Example and translation accepted; highlights await repair',
    CASE WHEN pi.expression_id IS NULL THEN it.card END
  FROM d10_jp_items it
  JOIN public.lexeme_processing_items pi ON pi.id=it.item_id
  JOIN public.entity_examples e ON
    (pi.expression_id IS NOT NULL AND e.expression_id=pi.expression_id)
    OR (pi.expression_id IS NULL AND e.lexeme_id=it.card)
  WHERE e.enrichment_evidence#>>'{review,highlight_review,status}'='pending'
    AND e.enrichment_evidence#>>'{review,status}'='accepted'
    AND greatest(e.created_at,e.updated_at)>=(SELECT j.created_at FROM public.lexeme_processing_jobs j WHERE j.id=p_job_id);


  -- C-1123-30 pos_unconfirmed fold: one row per grey card whose part of speech is not confirmed; its consequences
  -- are listed in the detail instead of separate rows
  WITH gone AS (
    DELETE FROM d10_jp_out o
    WHERE o.lexeme_id IS NOT NULL
      AND EXISTS (SELECT 1 FROM d10_jp_out p WHERE p.reason = 'pos_unconfirmed' AND p.lexeme_id = o.lexeme_id)
      AND (o.reason IN ('no_translation', 'no_translation_en', 'no_example', 'example_no_translation')
           OR (o.reason IN ('ai_rejected', 'no_unique_article', 'enrichment_error')
               AND coalesce(o.detail, '') ~ 'SELECTED_BM_ARTICLE_REQUIRED|POS_SCOPED_SOURCE_MISSING'))
    RETURNING o.lexeme_id, o.reason)
  UPDATE d10_jp_out p SET detail = coalesce(p.detail, '') || ' | also: ' || g.list
  FROM (SELECT gg.lexeme_id, string_agg(DISTINCT gg.reason, ', ' ORDER BY gg.reason) list FROM gone gg GROUP BY gg.lexeme_id) g
  WHERE p.reason = 'pos_unconfirmed' AND p.lexeme_id = g.lexeme_id;

  -- C-1201-03: an explicit empty-answer refusal is the root; missing fields stay in its detail.
  WITH roots AS (
    SELECT DISTINCT o.lexeme_id FROM d10_jp_out o
    WHERE o.reason='ai_rejected' AND o.lexeme_id IS NOT NULL
      AND o.detail LIKE '{%'
      AND private.d10_report_json_v1(o.detail)->>'code'='AI_NO_TRANSLATION_RETURNED'
      AND nullif(private.d10_report_json_v1(o.detail)#>>'{refusal,code}','') IS NOT NULL
  ), missing AS (
    DELETE FROM d10_jp_out o USING roots r WHERE o.lexeme_id=r.lexeme_id
      AND o.reason IN('no_translation','no_translation_en','no_example') RETURNING o.lexeme_id,o.reason
  )
  UPDATE d10_jp_out o SET detail=(private.d10_report_json_v1(o.detail)||jsonb_build_object('missing_fields',m.fields))::text
  FROM (SELECT q.lexeme_id,jsonb_agg(DISTINCT q.reason) fields FROM missing q GROUP BY q.lexeme_id) m
  WHERE o.lexeme_id=m.lexeme_id AND o.reason='ai_rejected' AND o.detail LIKE '{%';

  RETURN QUERY SELECT DISTINCT o.lemma, o.kind, o.reason, o.detail, o.lexeme_id FROM d10_jp_out o
    ORDER BY o.reason, o.lemma;
END;
$function$
$new$;
END $guard$;
DROP TRIGGER d10_function_word_card_mark_v1 ON public.lexemes;
CREATE TRIGGER d10_function_word_card_mark_v1 BEFORE INSERT OR UPDATE OF lemma,pos,is_learning_lexeme,dictionary_exclusion_reason
ON public.lexemes FOR EACH ROW EXECUTE FUNCTION public.d10_function_word_card_mark_v1();
INSERT INTO private.d10_c120104_backup_v1(key,payload)
SELECT 'lexeme:'||l.id,to_jsonb(l) FROM public.lexemes l
WHERE public.d10_is_reference_pos_v1(l.pos)
 AND (l.is_learning_lexeme IS DISTINCT FROM false OR nullif(l.dictionary_exclusion_reason,'') IS NULL OR (l.dictionary_exclusion_reason LIKE 'function_word%' AND l.dictionary_exclusion_reason<>'function_word_pos_reference'))
ON CONFLICT DO NOTHING;
UPDATE public.lexemes l SET is_learning_lexeme=false,
 dictionary_exclusion_reason=CASE WHEN nullif(l.dictionary_exclusion_reason,'') IS NULL OR l.dictionary_exclusion_reason LIKE 'function_word%'
 THEN 'function_word_pos_reference' ELSE l.dictionary_exclusion_reason END
WHERE public.d10_is_reference_pos_v1(l.pos)
 AND (l.is_learning_lexeme IS DISTINCT FROM false OR nullif(l.dictionary_exclusion_reason,'') IS NULL OR (l.dictionary_exclusion_reason LIKE 'function_word%' AND l.dictionary_exclusion_reason<>'function_word_pos_reference'));
