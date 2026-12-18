-- C-1218-32 · D124-a2.2: the Lexin field a translation row comes from (after the check of 18.12: the origin of a row must be known
-- in the data, not guessed from its text - holde 1873 got the translation of an idiom as a translation of the word).
--   Ukr-lem / B-lem   the translation of the entry's word         Ukr-def   the Ukrainian explanation
--   Ukr-idi / B-idi   the translation of an idiom of the entry (a word card takes it only when the idiom IS the card's lemma)
-- Written by lexin-enrichment-worker at every analysis; old rows get it at their next analysis. Additive only. Apply BEFORE
-- deploying lexin-enrichment-worker of C-1218-32.
ALTER TABLE public.entity_translations ADD COLUMN IF NOT EXISTS source_node_type text;
COMMENT ON COLUMN public.entity_translations.source_node_type IS 'C-1218-32: the Lexin field of the row (Ukr-lem, B-lem, Ukr-def, Ukr-idi, B-idi)';
