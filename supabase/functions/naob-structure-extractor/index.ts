import { sourceFetch, sourceHandler, throwIfSourceDeferred } from '../_shared/source-request.ts';
import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import {
  normalizeKey,
  runNaobStructureExtraction,
  safeStringify,
} from '../_shared/naob-structure-core.ts';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers':
    'authorization, x-client-info, apikey, content-type',
};

// D10 12.11.2026 (agreed, tempo item 3a): the extraction logic lives in
// _shared/naob-structure-core.ts (moved without behaviour changes) so that
// naob-expression-batch-worker runs it in-process. This function keeps the same
// HTTP input and answers for its other callers.

function jsonResponse(body: unknown, status = 200) {
  return Response.json(body, { status, headers: corsHeaders });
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

    const expressionLemma =
      body.expression_lemma == null
        ? null
        : normalizeKey(String(body.expression_lemma));

    const naobSlug =
      body.naob_slug == null ? null : normalizeKey(String(body.naob_slug));

    const sourceLemma =
      body.source_lemma == null ? null : normalizeKey(String(body.source_lemma));

    const forceRefresh = Boolean(body.force_refresh ?? false);
    const updateCatalog = Boolean(body.update_catalog ?? true);
    // D10 12.11.2026 (D15): ISO time of the job start; see fetchOrLoadNaobArticle
    const freshSince = typeof body.fresh_since === 'string' && !Number.isNaN(Date.parse(body.fresh_since))
      ? body.fresh_since : null;

    if (!expressionLemma || !naobSlug) {
      return jsonResponse(
        {
          ok: false,
          error: 'expression_lemma and naob_slug are required',
          example: {
            expression_lemma: 'ta hensyn til',
            source_lemma: 'ta',
            naob_slug: 'ta_2',
            force_refresh: false,
            update_catalog: true,
          },
        },
        400,
      );
    }

    const supabaseUrl = Deno.env.get('SUPABASE_URL');
    const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');

    if (!supabaseUrl || !serviceRoleKey) {
      return jsonResponse(
        {
          ok: false,
          error: 'Missing SUPABASE_URL or SUPABASE_SERVICE_ROLE_KEY',
        },
        500,
      );
    }

    const supabase = createClient(supabaseUrl, serviceRoleKey, {
      auth: { persistSession: false },
    });

    const result = await runNaobStructureExtraction({
      supabase,
      expressionLemma,
      naobSlug,
      sourceLemma,
      forceRefresh,
      updateCatalog,
      freshSince,
    });

    return jsonResponse(result.body, result.status);
  } catch (err) { throwIfSourceDeferred();
    return jsonResponse(
      {
        ok: false,
        stage: 'unhandled_exception',
        error: safeStringify(err),
        stack: err instanceof Error ? err.stack : null,
      },
      500,
    );
  }
}));