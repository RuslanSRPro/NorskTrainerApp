-- live definition (pg_get_functiondef), overloads: 1

-- args: p_id uuid, p_status text, p_quality text, p_canonical_form text, p_form_type text, p_grammatical_features jsonb, p_accepted_variants jsonb, p_source text, p_evidence jsonb, p_error_message text
CREATE OR REPLACE FUNCTION public.update_form_enrichment_status(p_id uuid, p_status text, p_quality text, p_canonical_form text, p_form_type text, p_grammatical_features jsonb, p_accepted_variants jsonb, p_source text, p_evidence jsonb, p_error_message text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
declare
  v_lexeme_id uuid;
  v_inferred_pos text;
begin
  update public.lexeme_form_enrichment
  set
    status = p_status,
    quality = p_quality,
    canonical_form = p_canonical_form,
    form_type = p_form_type,
    grammatical_features = coalesce(p_grammatical_features, '{}'::jsonb),
    accepted_variants = coalesce(p_accepted_variants, '[]'::jsonb),
    source = p_source,
    evidence = coalesce(p_evidence, '{}'::jsonb),
    error_message = p_error_message,
    updated_at = now()
  where id = p_id
  returning
    lexeme_id,
    coalesce(
      p_grammatical_features ->> 'pos',
      p_grammatical_features ->> 'inferred_pos'
    )
  into
    v_lexeme_id,
    v_inferred_pos;

  if p_status = 'done'
     and v_lexeme_id is not null
     and v_inferred_pos is not null
     and v_inferred_pos <> 'unknown'
  then
    update public.lexemes
    set
      pos = v_inferred_pos,
      updated_at = now()
    where id = v_lexeme_id
      and (
        pos is null
        or pos = 'unknown'
      );
  end if;
end;
$function$
