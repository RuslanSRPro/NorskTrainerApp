import { withSourceDeadline, requestDeadline, isSourceDeferred } from '../_shared/source-request.ts';
import { refreshNaobExpressionProof } from './naob-expression-proof.ts';
import { resolveExpressionArticleIdentity } from '../verification/adapters/expression-article.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { processSourceCheck } from './process-source-check.ts';
import type { SourceCheck } from './types.ts';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers':
    'authorization, x-client-info, apikey, content-type',
};

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', {
      headers: corsHeaders,
    });
  }

  try {
    const supabaseUrl = Deno.env.get('SUPABASE_URL');
    const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');

    if (!supabaseUrl || !serviceRoleKey) {
      throw new Error('Missing Supabase env variables');
    }

    const supabase = createClient(supabaseUrl, serviceRoleKey);

    const body = await req.json().catch(() => ({}));
    const deadline = requestDeadline(body.deadline_at, 30000);
    let budgetExhausted = false;
    let quotaDeferred = 0;
    const release = async (claims: any[], retryAt: string | null = null) => {
      if (!claims.length) return;
      const { error } = await supabase.rpc('d10_release_source_budget_v1', {
        p_claims: claims.map(c => ({id:c.id,claimed_at:c.claimed_at})), p_retry_at: retryAt,
      });
      if (error) throw new Error('SOURCE_RELEASE_FAILED:' + error.message);
    };

    const limit =
      typeof body.limit === 'number' && body.limit > 0
        ? body.limit
        : 5;

    const jobId =
      typeof body.job_id === 'string' && body.job_id.trim().length > 0
        ? body.job_id.trim()
        : null;

    const claimResult = await supabase.rpc(
      'd10_claim_source_budget_v1',
      {
        p_limit: limit,
        p_job_id: jobId,
      },
    );

    if (!claimResult) {
      throw new Error('claim_next_source_checks returned undefined');
    }

    if (claimResult.error) {
      throw claimResult.error;
    }

    const checks = claimResult.data;

    const results = [];

    const claimed = (checks ?? []) as SourceCheck[];
    for (let index = 0; index < claimed.length; index++) {
      const check = claimed[index];
      if (Date.now() >= deadline - 5000) {
        await release(claimed.slice(index)); budgetExhausted = true; break;
      }
      const startedAt = Date.now();
      try {
        const completedNormally = await withSourceDeadline(deadline, async () => {
        if (check.source === 'Ordbokene' && check.query_type === 'token') {
          const { data: item, error: itemError } = await supabase
            .from('lexeme_processing_items')
            .select('pos')
            .eq('id', check.item_id)
            .single();
          if (itemError) throw itemError;
          check.pos = item.pos;
          // Homonym articles (several Bokmål articles with this POS): the
          // resolved lexeme may already be bound to exactly one of them by
          // its authoritative forms projection. Pass that identity so the
          // Ordbøkene check can select it. No binding -> unchanged behaviour.
          check.bound_token_article_ids = null;
          if (check.lexeme_id && item.pos) {
            const { data: bindings, error: bindingError } = await supabase
              .from('lexeme_form_display_v2')
              .select('article_ids')
              .eq('lexeme_id', check.lexeme_id)
              .eq('dictionary_code', 'bm')
              .eq('pos', item.pos);
            if (bindingError) throw bindingError;
            const bound = new Set<string>();
            for (const row of bindings ?? []) {
              for (const id of (row as { article_ids: unknown[] | null }).article_ids ?? []) {
                if (id !== null && id !== undefined) bound.add(String(id));
              }
            }
            // D10 15.10.2026 (R9): plus the card's article bindings, so a new
            // second card (no forms yet) is checked against its own article.
            const { data: cardArticles, error: cardArticlesError } = await supabase
              .rpc('d10_lexeme_article_ids_v1', { p_lexeme_id: check.lexeme_id });
            if (cardArticlesError) throw cardArticlesError;
            for (const id of (cardArticles as unknown[] | null) ?? []) {
              if (id !== null && id !== undefined) bound.add(String(id));
            }
            check.bound_token_article_ids = bound.size ? [...bound] : null;
          }
          // D10 15.10.2026: cache level for an Ordbøkene outage. Without a
          // bound article, remember the article numbers of the last
          // successful exact search of this word (read only, no live call).
          check.cached_search_article_ids = null;
          check.cached_search_checked_at = null;
          if (!check.bound_token_article_ids?.length && item.pos) {
            const { data: cached, error: cachedError } = await supabase
              .rpc('d10_last_ordbokene_search_v1', { p_query: check.query, p_pos: item.pos });
            if (cachedError) throw cachedError;
            const row = Array.isArray(cached) ? cached[0] : null;
            if (row && Array.isArray(row.article_ids) && row.article_ids.length) {
              check.cached_search_article_ids = row.article_ids.map(String);
              check.cached_search_checked_at = row.checked_at ?? null;
            }
          }
        }
        // D10 15.10.2026 (step B): the other sources also get the card POS,
        // so their answer records whether it shows that part of speech.
        if (check.source !== 'Ordbokene' && check.query_type === 'token') {
          const { data: item, error: itemError } = await supabase
            .from('lexeme_processing_items')
            .select('pos')
            .eq('id', check.item_id)
            .single();
          if (itemError) throw itemError;
          check.pos = item?.pos ?? null;
        }
        // D10 07.11.2026 (D10_naob_family_v4): a NAOB uttrykk of the head word's article
        // (family 360 from NAOB) is answered by the NAOB check from that evidence.
        if (check.source === 'NAOB' && check.query_type === 'expression') {
          check.naob_registered_expression = null;
          const { data: item, error: itemError } = await supabase.from('lexeme_processing_items')
            .select('expression_id').eq('id', check.item_id).single();
          if (itemError) throw itemError;
          let knownSlugs: string[] = [];
          if (item?.expression_id) {
            const { data: prior, error: priorError } = await supabase.rpc('d10_naob_registered_expression_v1',
              { p_expression_id: item.expression_id, p_query: check.query });
            if (priorError) throw priorError;
            if (Array.isArray(prior?.slugs)) knownSlugs = prior.slugs;
          }
          check.naob_registered_expression = await refreshNaobExpressionProof(supabase, check.query, check.job_id, knownSlugs);
        }
        if (check.source === 'Ordbokene' && check.query_type === 'expression') {
          const { data: item, error: itemError } = await supabase
            .from('lexeme_processing_items').select('expression_id')
            .eq('id', check.item_id).single();
          if (itemError) throw itemError;
          // D10 28.10.2026 (agreed, variant B): an expression without a catalog
          // entry (a NAOB synonym, an analyze-text expression candidate) has no
          // own Ordbøkene article bound. Before, this threw here, the check
          // stayed 'processing' and failed only after three timeouts; now it is
          // answered at once: no bound own article -> not found (the adapter's
          // existing expression path, no network call).
          if (!item?.expression_id) {
            check.expected_expression_article = null;
            await processSourceCheck(supabase, check);
            results.push({ id: check.id, job_id: check.job_id, item_id: check.item_id, source: check.source,
              query: check.query, ok: true, without_expression_id: true });
            return false;
          }
          check.expression_id = item.expression_id;
          const { data: expression, error: expressionError } = await supabase
            .from('expression_catalog').select('lemma, normalized_key')
            .eq('id', check.expression_id).single();
          if (expressionError) throw expressionError;
          const { data: candidates, error: candidatesError } = await supabase
            .from('ordbokene_expression_candidates')
            .select('candidate_article_id,parent_article_id,normalized_key')
            .eq('promoted_expression_id', check.expression_id)
            .ilike('candidate_dictionary_code', 'bm')
            .ilike('parent_dictionary_code', 'bm')
            .eq('candidate_kind', 'expression')
            .in('status', ['promoted', 'duplicate']);
          if (candidatesError) throw candidatesError;
          const normalize = (s: string) => s.normalize('NFC').toLocaleLowerCase('nb-NO').trim().replace(/^å\s+/, '').replace(/\s+/g, ' ');
          check.expected_expression_article = normalize(expression.lemma) === normalize(check.query)
            ? resolveExpressionArticleIdentity(candidates ?? [], expression.normalized_key)
            : null;
        }
        await processSourceCheck(supabase, check);

        }, check.source === 'NAOB' ? {
          load: async () => {
            const {data,error}=await supabase.rpc('d10_source_budget_http_get_v1',{p_check_id:check.id});
            if(error)throw new Error('SOURCE_CHECKPOINT_READ_FAILED:'+error.message);
            return Array.isArray(data)?data:[];
          },
          save: async rows => {
            const {error}=await supabase.rpc('d10_source_budget_http_put_v1',{p_check_id:check.id,p_claimed_at:check.claimed_at,p_responses:rows});
            if(error)throw new Error('SOURCE_CHECKPOINT_SAVE_FAILED:'+error.message);
          },
        } : undefined);
        if (completedNormally === false) continue;
        results.push({
          duration_ms: Date.now() - startedAt,
          id: check.id,
          job_id: check.job_id,
          item_id: check.item_id,
          source: check.source,
          query: check.query,
          ok: true,
        });
      } catch (err) {
        if (isSourceDeferred(err)) {
          if (err.reason === 'source_quota') {
            await release([check], err.retryAt); quotaDeferred++;
            results.push({id:check.id,source:check.source,deferred:true,reason:err.reason,retry_at:err.retryAt,duration_ms:Date.now()-startedAt});
            continue;
          }
          await release(claimed.slice(index)); budgetExhausted = true; break;
        }
        // C-1123-23 (query 696: NAOB checks of 2 expressions ended "stayed in processing past timeout ... giving up"):
        // an error thrown here left the check 'processing'; only the 2-minute stale reset moved it on (+1 attempt), the
        // same error repeated until max_attempts and the real error was never stored. Now the check gets the usual
        // error path at once (update_lexeme_source_check_status 'error': retry with backoff, failed at max_attempts)
        // with the real message - only while it is still this worker's claim (status processing, same claim stamp).
        const message = err instanceof Error ? err.message : String(err);
        let recorded = false;
        try {
          const { data: current } = await supabase.from('lexeme_source_checks')
            .select('status, updated_at').eq('id', check.id).maybeSingle();
          if (current?.status === 'processing' && Date.parse(String(current.updated_at)) === Date.parse(String(check.claimed_at))) {
            const { error: recordError } = await supabase.rpc('update_lexeme_source_check_status', {
              p_check_id: check.id, p_status: 'error', p_error_code: 'worker_error',
              p_error_message: message.slice(0, 1000),
            });
            recorded = !recordError;
          }
        } catch { /* keep the old behaviour: the stale reset moves the check on */ }
        results.push({
          duration_ms: Date.now() - startedAt,
          id: check.id,
          job_id: check.job_id,
          item_id: check.item_id,
          source: check.source,
          query: check.query,
          ok: false,
          error: message,
          error_recorded: recorded,
        });
      }
    }

    return new Response(
      JSON.stringify({
        ok: true,
        job_id: jobId,
        claimed: checks?.length ?? 0,
        budget_exhausted: budgetExhausted,
        quota_deferred: quotaDeferred,
        completed: results.filter(r => r.ok === true).length,
        results,
      }),
      {
        headers: {
          ...corsHeaders,
          'Content-Type': 'application/json',
        },
      },
    );
  } catch (err) {
    return new Response(
      JSON.stringify({
        ok: false,
        error: err instanceof Error ? err.message : String(err),
      }),
      {
        status: 500,
        headers: {
          ...corsHeaders,
          'Content-Type': 'application/json',
        },
      },
    );
  }
});
