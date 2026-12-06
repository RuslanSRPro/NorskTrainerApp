-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.d10_apply_verified_compound_projection()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
declare v_parts text[];
begin
  v_parts := public.d10_verified_compound_parts(new.lexeme_id, new.lemma);
  if coalesce(array_length(v_parts, 1), 0) >= 2 then
    new.is_compound := true;
    new.compound_parts := v_parts;
    new.headword := new.lemma;
    new.morphology_source_lemma := coalesce(new.morphology_source_lemma, new.lemma);
  end if;
  return new;
end;
$function$
