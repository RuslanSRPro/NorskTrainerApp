import { sourceFetch, sourceHandler, throwIfSourceDeferred } from '../_shared/source-request.ts';
import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { rateLimitResponse, rateLimitRetrySeconds } from '../_shared/d10-rate-limit.ts';
import {
  type NaobArticleMemo,
  runNaobStructureExtraction,
} from '../_shared/naob-structure-core.ts';

// D10 12.11.2026 (agreed, tempo items 3a + 3b):
//  3a: the structure extraction runs in-process (_shared/naob-structure-core.ts)
//      instead of one HTTP call to naob-structure-extractor per candidate page
//      variant (Supabase limits function -> function calls; job ceb88be2: 462
//      extractor calls, ~11 min NAOB idle). Steps, order and answers are the same.
//  3b: `expressions: [...]` processes several expressions in one call; a page
//      variant is loaded and kept once per call (memo) for all of them. The old
//      single input (expression_lemma) answers exactly as before.

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers':
    'authorization, x-client-info, apikey, content-type',
};

// 3b: expressions of one call processed at the same time (pages shared via memo).
const BATCH_CONCURRENCY = 3;
const MAX_BATCH_EXPRESSIONS = 10;

function jsonResponse(body: unknown, status = 200) {
  return Response.json(body, { status, headers: corsHeaders });
}

function normalizeKey(value: string): string {
  return value.toLowerCase().trim().replace(/\s+/g, ' ');
}

let cachedClient: ReturnType<typeof createClient> | null = null;
function serviceClient(): ReturnType<typeof createClient> {
  if (cachedClient) return cachedClient;
  const supabaseUrl = Deno.env.get('SUPABASE_URL');
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!supabaseUrl || !serviceRoleKey) {
    throw new Error('Missing SUPABASE_URL or SUPABASE_SERVICE_ROLE_KEY');
  }
  cachedClient = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false },
  });
  return cachedClient;
}

// 3a: same inputs the HTTP handler of naob-structure-extractor read from its body
// (normalized lemma / slug / source, booleans, a parseable fresh_since or null),
// same {ok, status, data} shape the HTTP call returned.
async function invokeStructureExtractor(
  payload: {
    expression_lemma: string;
    source_lemma: string | null;
    naob_slug: string;
    force_refresh: boolean;
    fresh_since: string | null;
    update_catalog: boolean;
  },
  memo: NaobArticleMemo,
) {
  const freshSince = typeof payload.fresh_since === 'string' &&
      !Number.isNaN(Date.parse(payload.fresh_since))
    ? payload.fresh_since : null;
  const result = await runNaobStructureExtraction({
    supabase: serviceClient(),
    expressionLemma: normalizeKey(payload.expression_lemma),
    naobSlug: normalizeKey(payload.naob_slug),
    sourceLemma: payload.source_lemma == null ? null : normalizeKey(payload.source_lemma),
    forceRefresh: Boolean(payload.force_refresh),
    updateCatalog: Boolean(payload.update_catalog),
    freshSince,
    articleMemo: memo,
  });
  return {
    ok: result.status >= 200 && result.status < 300,
    status: result.status,
    data: result.body as any,
  };
}

// C-1207-01 (decided 07.12.2026): every homograph address of a word, from _1 on. Before only word, word_2, word_3:
// NAOB answers a word with homographs only by its numbered addresses (query 1013: fare, egg, blå, ha, komme, fryse
// without a number = no page), so word_1 was never tried - after the renumbering of early December the verb fare is
// fare_1 and «fare feil» could not be found. An expression may stand in several of these articles; the first page that
// registers it is the evidence.
export const NAOB_HOMOGRAPH_SUFFIXES = ['', '_1', '_2', '_3', '_4'];
export function buildCandidateSlugs(expressionLemma: string): string[] {
  const parts = normalizeKey(expressionLemma).split(' ').filter(Boolean);
  const candidates = new Set<string>();

  for (const part of parts) {
    for (const suffix of NAOB_HOMOGRAPH_SUFFIXES) candidates.add(`${part}${suffix}`);
  }

  return Array.from(candidates);
}

type ExpressionRequest = {
  expressionLemma: string;
  sourceLemma: string | null;
  inputCandidateSlugs: string[];
  forceRefresh: boolean;
  updateCatalog: boolean;
  freshSince: string | null;
};

// The per-expression logic of the old handler, unchanged: candidates in order,
// intermediate attempts without catalog update, the first matched variant is
// repeated with update_catalog, the answer body is the same.
async function processExpression(
  req: ExpressionRequest,
  memo: NaobArticleMemo,
): Promise<Record<string, unknown>> {
  const { expressionLemma, sourceLemma, inputCandidateSlugs, forceRefresh, updateCatalog, freshSince } = req;

  const candidateSlugs =
    inputCandidateSlugs.length > 0
      ? inputCandidateSlugs
      : buildCandidateSlugs(expressionLemma);

  const attempts = [];

  for (const naobSlug of candidateSlugs) {
    // Important:
    // intermediate attempts must NOT update expression_catalog.
    // Otherwise a failed early slug can temporarily write not_listed/unverified.
    const result = await invokeStructureExtractor({
      expression_lemma: expressionLemma,
      source_lemma: sourceLemma,
      naob_slug: naobSlug,
      force_refresh: forceRefresh,
      fresh_since: freshSince,
      update_catalog: false,
    }, memo);

    attempts.push({
      naob_slug: naobSlug,
      ok: result.ok,
      status: result.status,
      naob_status: result.data?.naob_status ?? null,
      diagnostic_status: result.data?.diagnostic_status ?? null,
      found_in: result.data?.found_in ?? null,
      catalog_update: result.data?.catalog_update ?? null,
      error: result.ok ? null : result.data?.error ?? result.data,
    });

    if (
      result.ok &&
      ['matched_uttrykk', 'matched_example'].includes(
        result.data?.diagnostic_status,
      )
    ) {
      let finalResult = result;

      if (updateCatalog) {
        finalResult = await invokeStructureExtractor({
          expression_lemma: expressionLemma,
          source_lemma: sourceLemma,
          naob_slug: naobSlug,
          force_refresh: false,
          fresh_since: freshSince,
          update_catalog: true,
        }, memo);
      }

      return {
        ok: true,
        expression_lemma: expressionLemma,
        matched: true,
        best_slug: naobSlug,
        best_result: finalResult.data,
        attempts,
      };
    }
  }

  return {
    ok: true,
    expression_lemma: expressionLemma,
    matched: false,
    best_slug: null,
    best_result: null,
    attempts,
    note:
      'No candidate slug produced matched_uttrykk or matched_example. Review attempts and consider adding manual candidate_slugs.',
  };
}

function readCandidateSlugs(value: unknown): string[] {
  return Array.isArray(value) ? value.map((v: unknown) => normalizeKey(String(v))) : [];
}

serve(sourceHandler(async (req) => {
  try {
    if (req.method === 'OPTIONS') {
      return new Response('ok', { headers: corsHeaders });
    }

    if (req.method !== 'POST') {
      return jsonResponse({ ok: false, error: 'Use POST' }, 405);
    }

    const body = await req.json().catch(() => ({}));

    const forceRefresh = Boolean(body.force_refresh ?? false);
    const updateCatalog = Boolean(body.update_catalog ?? true);
    // D10 12.11.2026 (D15): passed through to the structure extraction
    const freshSince = typeof body.fresh_since === 'string' ? body.fresh_since : null;
    const memo: NaobArticleMemo = new Map();

    // 3b: batch input. One result per input expression, in the input order; an
    // error of one expression is its own result and does not stop the others.
    if (Array.isArray(body.expressions)) {
      const inputs = body.expressions as Array<Record<string, unknown>>;
      if (inputs.length === 0 || inputs.length > MAX_BATCH_EXPRESSIONS) {
        return jsonResponse({ ok: false, error: `expressions must hold 1..${MAX_BATCH_EXPRESSIONS} items` }, 400);
      }
      const results: Array<Record<string, unknown>> = new Array(inputs.length);
      let next = 0;
      let rateLimitSeconds: number | null = null;
      const runOne = async (index: number) => {
        const input = inputs[index] ?? {};
        const expressionLemma = input.expression_lemma == null
          ? null : normalizeKey(String(input.expression_lemma));
        if (!expressionLemma) {
          results[index] = { ok: false, status: 400, error: 'expression_lemma is required' };
          return;
        }
        try {
          results[index] = { status: 200, ...(await processExpression({
            expressionLemma,
            sourceLemma: input.source_lemma == null ? null : normalizeKey(String(input.source_lemma)),
            inputCandidateSlugs: readCandidateSlugs(input.candidate_slugs),
            forceRefresh, updateCatalog, freshSince,
          }, memo)) };
        } catch (err) { throwIfSourceDeferred();
          const seconds = rateLimitRetrySeconds(err);
          if (seconds) rateLimitSeconds = Math.max(rateLimitSeconds ?? 0, seconds);
          results[index] = seconds
            ? { ok: false, status: 429, expression_lemma: expressionLemma, stage: 'rate_limited',
                error: 'EDGE_FUNCTION_RATE_LIMITED', retry_after_seconds: seconds }
            : { ok: false, status: 500, expression_lemma: expressionLemma, stage: 'unhandled_exception',
                error: err instanceof Error ? err.message : String(err),
                stack: err instanceof Error ? err.stack : null };
        }
      };
      const lanes = Array.from({ length: Math.min(BATCH_CONCURRENCY, inputs.length) }, async () => {
        while (next < inputs.length) await runOne(next++);
      });
      await Promise.all(lanes);
      return jsonResponse({
        ok: true,
        mode: 'batch',
        count: inputs.length,
        pages_loaded: memo.size,
        rate_limited_seconds: rateLimitSeconds,
        results,
      });
    }

    const expressionLemma =
      body.expression_lemma == null
        ? null
        : normalizeKey(String(body.expression_lemma));

    const sourceLemma =
      body.source_lemma == null ? null : normalizeKey(String(body.source_lemma));

    const inputCandidateSlugs = readCandidateSlugs(body.candidate_slugs);

    if (!expressionLemma) {
      return jsonResponse(
        {
          ok: false,
          error: 'expression_lemma is required',
          example: {
            expression_lemma: 'legge merke til',
            candidate_slugs: ['legge', 'legge_2', 'merke', 'merke_2'],
            update_catalog: true,
          },
        },
        400,
      );
    }

    return jsonResponse(await processExpression({
      expressionLemma, sourceLemma, inputCandidateSlugs, forceRefresh, updateCatalog, freshSince,
    }, memo));
  } catch (err) { throwIfSourceDeferred();
    // D10 12.11.2026 (tempo 1): platform limit on function -> function calls.
    const rateLimitSeconds = rateLimitRetrySeconds(err);
    if (rateLimitSeconds) {
      return rateLimitResponse(rateLimitSeconds, {}, corsHeaders);
    }
    return jsonResponse(
      {
        ok: false,
        stage: 'unhandled_exception',
        error: err instanceof Error ? err.message : String(err),
        stack: err instanceof Error ? err.stack : null,
      },
      500,
    );
  }
}));
