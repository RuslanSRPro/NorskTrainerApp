-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.auto_fill_cefr_from_kelly()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
  SELECT k.cefr_level, k.rank
  INTO new.cefr_level, new.frequency_rank
  FROM public.kelly_import_staging k
  WHERE lower(k.lemma) = lower(new.lemma)
  LIMIT 1;

  -- Set source only if Kelly matched
  IF new.cefr_level IS NOT NULL THEN
    new.cefr_source := 'kelly_corpus';
  END IF;

  RETURN new;
END;
$function$
