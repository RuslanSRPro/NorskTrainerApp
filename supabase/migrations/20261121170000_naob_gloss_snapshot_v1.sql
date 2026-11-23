-- C-1121-06: provenance of the HTML actually parsed. Old rows remain unknown.
BEGIN;
ALTER TABLE public.naob_expression_glosses
  ADD COLUMN IF NOT EXISTS source_fetched_at timestamptz,
  ADD COLUMN IF NOT EXISTS source_html_sha256 text,
  ADD COLUMN IF NOT EXISTS extracted_at timestamptz;
COMMIT;
SELECT column_name, data_type
FROM information_schema.columns
WHERE table_schema = 'public' AND table_name = 'naob_expression_glosses'
  AND column_name IN ('source_fetched_at', 'source_html_sha256', 'extracted_at')
ORDER BY column_name;
