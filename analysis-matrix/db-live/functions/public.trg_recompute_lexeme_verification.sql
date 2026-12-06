-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.trg_recompute_lexeme_verification()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
  NEW.verification := CASE
    WHEN NEW.verification_status IN ('multi_source', 'authoritative')
         AND NEW.verification_tier IN ('dictionary_entry', 'dictionary_match')
      THEN 'verified_dictionary'
    WHEN NEW.verification_status = 'usage_verified'
      THEN 'verified_dictionary'
    WHEN NEW.verification_status = 'candidate'
         OR NEW.verification_tier = 'candidate'
      THEN 'ai_candidate'
    ELSE NEW.verification
  END;
  RETURN NEW;
END;
$function$
