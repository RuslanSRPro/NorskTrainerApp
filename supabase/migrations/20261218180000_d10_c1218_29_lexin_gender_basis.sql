-- C-1218-29 · D124-a2.2: the basis of the gender of a Lexin entry (after the check of C-1218-28, 18.12.2026). The gender read from
-- an article («en (ei) …», «et …») is the complete set the dictionary gives; the gender read from the definite singular («boken»)
-- is one attested gender, not the whole set. Additive only. Apply BEFORE deploying lexin-enrichment-worker of C-1218-29.
ALTER TABLE public.entity_translations ADD COLUMN IF NOT EXISTS source_gender_basis text;
COMMENT ON COLUMN public.entity_translations.source_gender_basis IS 'C-1218-29: article | definite_form - what the gender of the Lexin entry was read from';
