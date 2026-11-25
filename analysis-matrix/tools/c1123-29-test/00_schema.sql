CREATE EXTENSION IF NOT EXISTS pgcrypto;
CREATE SCHEMA IF NOT EXISTS private;
DO $r$ BEGIN CREATE ROLE anon; EXCEPTION WHEN duplicate_object THEN NULL; END $r$;
DO $r$ BEGIN CREATE ROLE authenticated; EXCEPTION WHEN duplicate_object THEN NULL; END $r$;
CREATE TABLE public.lexemes(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), lemma text NOT NULL, pos text, homograph_key text,
  display_form text, source text, dictionary_status text DEFAULT 'active', is_learning_lexeme boolean DEFAULT true,
  dictionary_exclusion_reason text, verification_status text, verification_evidence jsonb,
  created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now());
CREATE UNIQUE INDEX lexemes_lemma_pos_homograph_unique ON public.lexemes(lemma, pos, homograph_key);
CREATE TABLE public.expression_catalog(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), lexeme_id uuid, normalized_key text UNIQUE, lemma text);
CREATE TABLE public.entity_translations(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), lexeme_id uuid, expression_id uuid,
  language_code text, translation text, source text, source_entry_id text, source_pos text);
CREATE TABLE public.entity_examples(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), lexeme_id uuid, expression_id uuid,
  language_code text, example_text text);
CREATE TABLE public.learning_progress(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid NOT NULL, lexeme_id uuid NOT NULL,
  repetitions int, UNIQUE(user_id, lexeme_id));
CREATE TABLE public.reviews(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), lexeme_id uuid);
CREATE TABLE public.lexeme_form_display_v2(lexeme_id uuid, form_key text, dictionary_code text DEFAULT 'bm', article_id bigint,
  pos text, primary_values text[], alternative_values text[] DEFAULT '{}', display_order int DEFAULT 0, PRIMARY KEY(lexeme_id, form_key));
CREATE TABLE private.authoritative_morphology_article_bindings_v2(lexeme_id uuid, dictionary_code text, article_id bigint, pos text, is_active boolean);
CREATE TABLE public.lexeme_processing_items(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), job_id uuid, lexeme_id uuid,
  expression_id uuid, created_at timestamptz DEFAULT now(), result_summary jsonb);
CREATE TABLE private.d10_naob_homograph_cards_v1(main_lexeme_id uuid, slug text, decision text);
CREATE TABLE IF NOT EXISTS private.d10_lexeme_merge_links_v1 (
  id bigserial PRIMARY KEY, hidden_lexeme_id uuid NOT NULL REFERENCES public.lexemes(id) ON DELETE CASCADE,
  visible_lexeme_id uuid NOT NULL REFERENCES public.lexemes(id) ON DELETE CASCADE, reason text NOT NULL, article_id bigint,
  job_id uuid, state text NOT NULL CHECK (state IN ('hidden', 'restored')), previous_dictionary_status text,
  previous_exclusion_reason text, evidence jsonb NOT NULL DEFAULT '{}'::jsonb, created_at timestamptz NOT NULL DEFAULT now(),
  restored_at timestamptz, restored_job_id uuid);
CREATE TABLE IF NOT EXISTS private.d10_duplicate_policy_backup_v1(key text PRIMARY KEY,payload jsonb NOT NULL,created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE IF NOT EXISTS private.d10_expression_alias_candidates_v1 (alias_lexeme_id uuid PRIMARY KEY, canonical_lexeme_id uuid NOT NULL,
 identity_key text NOT NULL, reason text NOT NULL, state text NOT NULL DEFAULT 'pending_review', first_seen_at timestamptz NOT NULL DEFAULT now(),
 last_seen_at timestamptz NOT NULL DEFAULT now(), evidence jsonb NOT NULL DEFAULT '{}');
CREATE FUNCTION private.d10_problem_cards_apply_v1(p_ids uuid[]) RETURNS integer LANGUAGE sql AS $$ SELECT 0 $$;
