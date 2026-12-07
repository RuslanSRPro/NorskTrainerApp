ALTER TABLE public.lexemes ADD COLUMN IF NOT EXISTS dictionary_status text DEFAULT 'active',
  ADD COLUMN IF NOT EXISTS is_learning_lexeme boolean DEFAULT false, ADD COLUMN IF NOT EXISTS dictionary_exclusion_reason text;
ALTER TABLE public.expression_catalog ADD COLUMN IF NOT EXISTS display_form text, ADD COLUMN IF NOT EXISTS expression_subtype text,
  ADD COLUMN IF NOT EXISTS translation_ua text, ADD COLUMN IF NOT EXISTS translation_en text, ADD COLUMN IF NOT EXISTS example text,
  ADD COLUMN IF NOT EXISTS notes_ua text, ADD COLUMN IF NOT EXISTS cefr text, ADD COLUMN IF NOT EXISTS frequency_level text,
  ADD COLUMN IF NOT EXISTS frequency_rank int, ADD COLUMN IF NOT EXISTS source_naob boolean, ADD COLUMN IF NOT EXISTS source_wiktionary boolean,
  ADD COLUMN IF NOT EXISTS source_gemini boolean, ADD COLUMN IF NOT EXISTS source_ordbokene boolean, ADD COLUMN IF NOT EXISTS source_manual boolean,
  ADD COLUMN IF NOT EXISTS source_urls jsonb, ADD COLUMN IF NOT EXISTS raw_sources jsonb, ADD COLUMN IF NOT EXISTS verification text,
  ADD COLUMN IF NOT EXISTS created_at timestamptz DEFAULT now();
CREATE UNIQUE INDEX IF NOT EXISTS expression_catalog_nk ON public.expression_catalog(normalized_key);
CREATE TABLE IF NOT EXISTS private.d10_c120117_backup_v1(key text PRIMARY KEY, payload jsonb);
CREATE TABLE IF NOT EXISTS private.d10_job_family_injections_v1(job_id uuid, expression_id uuid, item_id uuid, created_at timestamptz DEFAULT now());
CREATE OR REPLACE FUNCTION public.recompute_expression_score(uuid) RETURNS void LANGUAGE sql AS $$select$$;
DROP FUNCTION IF EXISTS public.d10_bind_orphan_expression_items_v1(uuid, uuid[]);
