CREATE SCHEMA IF NOT EXISTS private;
DO $$ BEGIN CREATE ROLE anon; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN CREATE ROLE authenticated; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN CREATE ROLE service_role; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
CREATE TABLE public.lexemes(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), lemma text, pos text, homograph_key text DEFAULT '',
  dictionary_status text DEFAULT 'active', dictionary_exclusion_reason text, updated_at timestamptz);
CREATE TABLE public.naob_article_cache(normalized_key text PRIMARY KEY, lemma text, url text, html text, fetched_at timestamptz, updated_at timestamptz);
CREATE TABLE public.naob_expression_glosses(id bigserial PRIMARY KEY, normalized_key text, naob_slug text, anchor_id text, anchor_id_source text,
  expression_lemma text, gloss_text text, gloss_type text, context_label text, gloss_index int, extractor_version int,
  source_fetched_at timestamptz, source_html_sha256 text, extracted_at timestamptz DEFAULT now(), stale_at timestamptz,
  UNIQUE(normalized_key,naob_slug,anchor_id,gloss_index));
CREATE TABLE private.naob_gloss_publications_v1(slug text PRIMARY KEY, source_fetched_at timestamptz, source_html_sha256 text, extractor_version int, row_count int, completed_at timestamptz DEFAULT now());
CREATE TABLE private.d10_naob_homograph_cards_v1 (
  main_lexeme_id uuid NOT NULL REFERENCES public.lexemes(id) ON DELETE CASCADE,
  slug text NOT NULL CHECK (slug ~ '^[A-Za-z0-9%._-]+$'),
  decision text NOT NULL CHECK (decision IN ('main_article', 'r9_card', 'r8_same_forms', 'skipped')),
  hgno integer, card_lexeme_id uuid REFERENCES public.lexemes(id) ON DELETE SET NULL, definition text,
  evidence jsonb NOT NULL DEFAULT '{}'::jsonb, job_id uuid, decided_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (main_lexeme_id, slug));
CREATE UNIQUE INDEX ON private.d10_naob_homograph_cards_v1 (card_lexeme_id) WHERE card_lexeme_id IS NOT NULL;
CREATE TABLE private.d10_naob_homograph_history_v2 (id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 main_lexeme_id uuid,slug text,event text NOT NULL,previous jsonb NOT NULL,incoming jsonb, recorded_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE private.d10_lexeme_merge_links_v1(id bigserial PRIMARY KEY, hidden_lexeme_id uuid, visible_lexeme_id uuid, reason text, evidence jsonb, state text, created_at timestamptz default now());
CREATE FUNCTION public.d10_naob_glosses_prune_v1(p_slug text, p_rows jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT '{"pruned":"v1"}'::jsonb $$;
CREATE FUNCTION public.d10_naob_glosses_prune_v2(p_slug text, p_rows jsonb, p_empty boolean) RETURNS jsonb LANGUAGE sql AS $$ SELECT '{"pruned":"v2"}'::jsonb $$;
CREATE FUNCTION public.get_job_problem_items_v1(p_job_id uuid) RETURNS TABLE(lemma text, kind text, reason text, detail text, lexeme_id uuid) LANGUAGE sql AS $$ SELECT NULL::text,NULL::text,NULL::text,NULL::text,NULL::uuid WHERE false $$;
CREATE FUNCTION public.d10_publish_naob_glosses_v1(p_slug text, p_fetched_at timestamptz, p_sha256 text, p_version integer, p_rows jsonb, p_prune boolean DEFAULT false, p_empty_verified boolean DEFAULT false) RETURNS jsonb LANGUAGE sql AS $$ SELECT '{}'::jsonb $$;
