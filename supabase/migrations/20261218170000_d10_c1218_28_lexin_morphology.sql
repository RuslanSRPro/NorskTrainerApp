-- C-1218-28 · D124-a2.2 step 1 (moved from point 7 by the user 18.12.2026): the gender and the inflection text of a Lexin entry
-- on its translation rows. source_pos (existing column, empty for Lexin until now) gets the entry's part of speech from the same
-- worker. Written by lexin-enrichment-worker at every analysis (no paid calls); old rows get them at their next analysis.
--   source_gender      m / f / n or a variant set such as m/f, from the article («en (ei) …») or the definite singular
--                      («kurset» -> n); null when the text proves nothing (plural only, no inflection) - such a candidate waits
--   source_morphology  the E-mor / N-mor text of the entry as Lexin gives it (the basis of the gender, for audit)
-- Additive only: no existing column, function or row changes. Apply BEFORE deploying the worker (it writes these columns).
ALTER TABLE public.entity_translations ADD COLUMN IF NOT EXISTS source_gender text;
ALTER TABLE public.entity_translations ADD COLUMN IF NOT EXISTS source_morphology text;
COMMENT ON COLUMN public.entity_translations.source_gender IS 'C-1218-28: gender of the Lexin entry (m, f, n or e.g. m/f) from its article or definite singular; null = not proven';
COMMENT ON COLUMN public.entity_translations.source_morphology IS 'C-1218-28: E-mor / N-mor text of the Lexin entry as given by Lexin';
