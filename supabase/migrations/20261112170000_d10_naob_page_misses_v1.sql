-- D10_naob_page_misses_v1 (12.11.2026, tempo): NAOB pages that do not exist are remembered per analysis.
-- Found (Test-NaobSlugMiss 20:21): candidate page variants (ta_3, av_3, dage_2, bare "ta") answer 404 or redirect to
-- the NAOB search. Such pages were never cached, so every call asked NAOB again (ta: 17 calls per job, each tries the
-- same missing variants). Now _shared/naob-structure-core.ts records the miss here and, within the same analysis
-- (checked_at >= fresh_since = job start, rule D15), answers "no such page" without asking NAOB. A new analysis or the
-- Audit checks once more (a page NAOB adds later is found). Only 404 / search redirect are recorded, never other errors.
-- RLS on, no policies: only service_role (the Edge Functions) reads and writes.

CREATE TABLE IF NOT EXISTS public.naob_page_misses (
  normalized_key text PRIMARY KEY,
  http_status integer,
  final_url text,
  checked_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.naob_page_misses ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.naob_page_misses FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON public.naob_page_misses TO service_role;

COMMENT ON TABLE public.naob_page_misses IS
  'D10 12.11.2026: NAOB page variants that answered 404 / search redirect; used within one analysis (checked_at >= fresh_since).';

SELECT 'naob_page_misses exists' AS check_name, (to_regclass('public.naob_page_misses') IS NOT NULL)::text AS result
UNION ALL
SELECT 'rls enabled', (SELECT relrowsecurity FROM pg_class WHERE oid = 'public.naob_page_misses'::regclass)::text
UNION ALL
SELECT 'anon cannot select', (NOT has_table_privilege('anon', 'public.naob_page_misses', 'SELECT'))::text;
