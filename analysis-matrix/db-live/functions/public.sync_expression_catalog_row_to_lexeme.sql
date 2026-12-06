-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.sync_expression_catalog_row_to_lexeme()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if new.lexeme_id is null then
    return new;
  end if;

  update public.lexemes l
  set
    display_form = coalesce(l.display_form, new.display_form, new.lemma),
    translation_ua = coalesce(new.translation_ua, l.translation_ua),
    translation_en = coalesce(new.translation_en, l.translation_en),
    example = coalesce(new.example, l.example),
    notes = coalesce(new.notes_ua, l.notes),
    frequency_level = coalesce(new.frequency_level, l.frequency_level),
    frequency_rank = coalesce(new.frequency_rank, l.frequency_rank),
    importance_score = coalesce(new.importance_score, l.importance_score),

    verification_status = coalesce(new.verification_status, l.verification_status),
    verification_method = coalesce(new.verification_method, l.verification_method),
    verification_source = coalesce(new.verification_source, l.verification_source),
    verification_version = coalesce(new.verification_version, l.verification_version),
    verification_method_version = coalesce(new.verification_method_version, l.verification_method_version),
    last_verification_run = coalesce(new.last_verification_run, l.last_verification_run),
    source_checked_at = coalesce(new.source_checked_at, l.source_checked_at),
    verification_tier = coalesce(new.verification_tier, l.verification_tier),
    verification_evidence = coalesce(new.verification_evidence, l.verification_evidence),
    source_verified = coalesce(new.source_verified, l.source_verified),

    updated_at = now()
  where l.id = new.lexeme_id
    and l.pos = 'expression';

  return new;
end;
$function$
