import { sourceFetch, throwIfSourceDeferred } from './source-request.ts';
declare const EdgeRuntime: { waitUntil(promise: Promise<unknown>): void };
import { unitIdentityKey } from './unit-identity.ts';
// D10 12.11.2026 (agreed, tempo item 3a): the logic of naob-structure-extractor,
// moved here WITHOUT changing its behaviour, so naob-expression-batch-worker can
// run it in-process instead of one HTTP call per candidate page variant
// (Supabase limits function -> function calls: 30 per call chain per 60 s;
// job ceb88be2: 462 extractor calls, NAOB idle ~11 min). naob-structure-extractor
// stays a thin HTTP wrapper with the same input and answers.
// Moved verbatim from naob-structure-extractor/index.ts (12.11.2026); additions are
// marked "tempo 3": loadNaobArticle (per-call page memo) and coreResult.
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { decodeHtmlEntities as decodeSharedHtmlEntities } from './html-entities.ts';

export type NaobStatus = 'uttrykk' | 'example' | 'not_found';
export type NormalizedNaobStatus = 'uttrykk' | 'example' | 'not_listed';

export type DiagnosticStatus =
  | 'matched_uttrykk'
  | 'matched_example'
  | 'expression_found_unstructured'
  | 'expression_not_found_in_article';

export function normalizeKey(value: string): string {
  return value.toLowerCase().trim().replace(/\s+/g, ' ');
}

export function safeStringify(value: unknown): string {
  try {
    if (value instanceof Error) return value.message;
    if (typeof value === 'string') return value;
    return JSON.stringify(value, null, 2);
  } catch { throwIfSourceDeferred();
    return String(value);
  }
}

export function buildNaobArticleUrl(naobSlug: string): string {
  return `https://naob.no/ordbok/${encodeURIComponent(naobSlug)}`;
}

export function isSearchPage(finalUrl: string): boolean {
  return finalUrl.includes('/søk') || finalUrl.includes('/sok');
}

// C-1118-08 (19.11.2026): the one shared decoder (all named and numeric entities; before only å/ø/æ and a few
// signs, so «&eacute;n fugl ...», «&ndash;», «&laquo;» stayed in the stored texts)
const decodeHtmlEntities = decodeSharedHtmlEntities;

export function stripHtml(value: string): string {
  return decodeHtmlEntities(
    value
      .replace(/<script[\s\S]*?<\/script>/gi, ' ')
      .replace(/<style[\s\S]*?<\/style>/gi, ' ')
      .replace(/<[^>]+>/g, ' ')
      .replace(/\s+/g, ' ')
      .trim(),
  );
}

export async function invokeFunction(
  functionName: string,
  payload: Record<string, unknown>,
): Promise<{ ok: boolean; status: number; data: unknown }> {
  const supabaseUrl = Deno.env.get('SUPABASE_URL');
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');

  if (!supabaseUrl || !serviceRoleKey) {
    throw new Error('Missing SUPABASE_URL or SUPABASE_SERVICE_ROLE_KEY');
  }

  const response = await sourceFetch(
    `${supabaseUrl}/functions/v1/${functionName}`,
    {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${serviceRoleKey}`,
        apikey: serviceRoleKey,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify(payload),
    },
  );

  const text = await response.text();
  let data: unknown;
  try {
    data = JSON.parse(text);
  } catch { throwIfSourceDeferred();
    data = { raw: text };
  }

  return { ok: response.ok, status: response.status, data };
}

export function findExpressionInHtml(
  html: string,
  expressionLemma: string,
): {
  naob_status: NaobStatus;
  diagnostic_status: DiagnosticStatus;
  found_in: string | null;
  match_context: string | null;
} {
  const needle = normalizeKey(expressionLemma);

  const tocStart = html.indexOf('UTTRYKKSFORTEGNELSE');
  const tocEnd = html.indexOf('BETYDNING OG BRUK', tocStart);

  if (tocStart !== -1 && tocEnd !== -1) {
    const toc = html.slice(tocStart, tocEnd);
    const anchorRe = /href="#[^"]+">([\s\S]*?)<\/a>/g;

    let m: RegExpExecArray | null;
    while ((m = anchorRe.exec(toc)) !== null) {
      const linkText = normalizeKey(stripHtml(m[1]));
      const linkBase = linkText.replace(/\s*\(.*\)$/, '').trim();

      if (linkText === needle || linkBase === needle) {
        return {
          naob_status: 'uttrykk',
          diagnostic_status: 'matched_uttrykk',
          found_in: 'UTTRYKKSFORTEGNELSE anchor',
          match_context: m[0],
        };
      }
    }
  }

  const uttrykkRe =
    /<div[^>]*class="[^"]*\buttrykk\b[^"]*\binline-eske\b[^"]*"[^>]*>([\s\S]*?)<\/div>/g;

  let um: RegExpExecArray | null;
  while ((um = uttrykkRe.exec(html)) !== null) {
    const divText = normalizeKey(stripHtml(um[1]));
    const divBase = divText.replace(/\s*\(.*\)$/, '').trim();

    if (divText === needle || divBase === needle) {
      return {
        naob_status: 'uttrykk',
        diagnostic_status: 'matched_uttrykk',
        found_in: 'UTTRYKK headword › div.uttrykk.inline-eske',
        match_context: html.slice(um.index, um.index + um[0].length + 400),
      };
    }
  }

  const redeksRe =
    /<div[^>]*class="[^"]*\bredeks\b[^"]*\binline-eske\b[^"]*"[^>]*>([\s\S]*?)<\/div>/g;

  let rm: RegExpExecArray | null;
  while ((rm = redeksRe.exec(html)) !== null) {
    const divText = normalizeKey(stripHtml(rm[1]));

    if (
      divText === needle ||
      needle.startsWith(divText + ' ') ||
      divText.startsWith(needle)
    ) {
      const pos = rm.index;
      const before = html.slice(Math.max(0, pos - 6000), pos);

      const overskriftRe =
        /<div[^>]*class="[^"]*\boverskrift\b[^"]*"[^>]*>([\s\S]*?)<\/div>/g;

      let lastOverskrift = '';
      let om: RegExpExecArray | null;

      while ((om = overskriftRe.exec(before)) !== null) {
        lastOverskrift = stripHtml(om[1]).trim().toUpperCase();
      }

      const naobStatus: NaobStatus =
        lastOverskrift === 'EKSEMPLER'
          ? 'example'
          : lastOverskrift === 'UTTRYKK'
            ? 'uttrykk'
            : 'not_found';

      return {
        naob_status: naobStatus,
        diagnostic_status:
          naobStatus === 'example'
            ? 'matched_example'
            : naobStatus === 'uttrykk'
              ? 'matched_uttrykk'
              : 'expression_found_unstructured',
        found_in: `${lastOverskrift || 'unknown'} › div.redeks.inline-eske`,
        match_context: html.slice(
          Math.max(0, pos - 300),
          pos + rm[0].length + 300,
        ),
      };
    }
  }

  const plainText = stripHtml(html);
  const lowerPlainText = plainText.toLowerCase();
  const pos = lowerPlainText.indexOf(needle);

  if (pos !== -1) {
    return {
      naob_status: 'not_found',
      diagnostic_status: 'expression_found_unstructured',
      found_in: 'unknown_context',
      match_context: plainText.slice(Math.max(0, pos - 250), pos + 350),
    };
  }

  return {
    naob_status: 'not_found',
    diagnostic_status: 'expression_not_found_in_article',
    found_in: null,
    match_context: null,
  };
}

// D10 12.11.2026 (agreed, rule D15): within one analysis every NAOB page is read
// from the source once. fresh_since = start of the job: a cached page fetched
// on or after it is this analysis' fresh copy and is used; an older one is
// fetched again (the Audit gets a fresh fingerprint). force_refresh keeps its
// old meaning (always fetch) for manual calls.
export async function fetchOrLoadNaobArticle(args: {
  supabase: ReturnType<typeof createClient<any>>;
  naobSlug: string;
  forceRefresh: boolean;
  freshSince?: string | null;
}) {
  const normalizedSlug = normalizeKey(args.naobSlug);
  const articleUrl = buildNaobArticleUrl(normalizedSlug);
  // C-1123-20: the HTML already cached (stale copy) - a fresh fetch with the same HTML does not rewrite it
  let cachedHtml: string | null = null;

  if (!args.forceRefresh) {
    const { data: cached, error } = await args.supabase
      .from('naob_article_cache')
      .select('html, url, fetched_at')
      .eq('normalized_key', normalizedSlug)
      .maybeSingle();

    if (error) throw error;
    if (typeof cached?.html === 'string') cachedHtml = cached.html;

    const freshEnough = !args.freshSince || (cached?.fetched_at &&
      Date.parse(String(cached.fetched_at)) >= Date.parse(args.freshSince));
    if (cached?.html && freshEnough) {
      return {
        cache_hit: true,
        html: cached.html as string,
        article_url: articleUrl,
        final_url: cached.url as string,
      };
    }

    // D10 12.11.2026 (tempo, miss cache): this analysis already learned that NAOB
    // has no page here (404 / search) - answer the same without asking NAOB.
    // Only within one analysis (checked_at >= fresh_since, rule D15).
    if (args.freshSince) {
      const { data: miss, error: missError } = await args.supabase
        .from('naob_page_misses')
        .select('http_status, final_url, checked_at')
        .eq('normalized_key', normalizedSlug)
        .gte('checked_at', args.freshSince)
        .maybeSingle();
      if (missError) {
        console.warn('naob-structure-core: miss cache read failed', normalizedSlug, safeStringify(missError));
      } else if (miss) {
        throw new Error(
          `NAOB fetch failed. status=404, url=${articleUrl}, final_url=${miss.final_url ?? ''}, known_miss_since=${miss.checked_at}`,
        );
      }
    }
  }

  const response = await sourceFetch(articleUrl, {
    method: 'GET',
    headers: {
      'User-Agent':
        'NorskTrainerApp/1.0 educational lexical research contact=annasubbotina11@gmail.com',
      Accept:
        'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
      'Accept-Language': 'nb,no;q=0.9,en;q=0.5',
    },
    redirect: 'follow',
  });

  const html = await response.text();

  // D10 12.11.2026 (tempo, miss cache): remember "no such page" (404 / search
  // redirect) for this analysis. Best effort: a failed write changes nothing else.
  // The double-encoded search address (s%C3%83%C2%B8k) answers 404 and lands here too.
  if (isSearchPage(response.url) || response.status === 404) {
    const { error: missWriteError } = await args.supabase
      .from('naob_page_misses')
      .upsert({
        normalized_key: normalizedSlug,
        http_status: response.status,
        final_url: response.url,
        checked_at: new Date().toISOString(),
      }, { onConflict: 'normalized_key' });
    if (missWriteError) {
      console.warn('naob-structure-core: miss cache write failed', normalizedSlug, safeStringify(missWriteError));
    }
  }

  if (isSearchPage(response.url)) {
    throw new Error(
      `NAOB redirected to search page. naob_slug may be incorrect. article_url=${articleUrl}, final_url=${response.url}`,
    );
  }

  if (!response.ok) {
    throw new Error(
      `NAOB fetch failed. status=${response.status}, url=${articleUrl}, final_url=${response.url}`,
    );
  }

  // C-1123-20 (query 687: NAOB page cache writes): every analysis fetches its pages fresh (rule D15) and wrote the
  // whole HTML again (~40 KB, TOAST + WAL) even when it had not changed. Same HTML -> only url / fetched_at /
  // updated_at change (the stored HTML is not rewritten); new or changed HTML -> upsert as before.
  const now = new Date().toISOString();
  const { error: upsertError } = cachedHtml !== null && cachedHtml === html
    ? await args.supabase
      .from('naob_article_cache')
      .update({ url: response.url, fetched_at: now, updated_at: now })
      .eq('normalized_key', normalizedSlug)
    : await args.supabase
      .from('naob_article_cache')
      .upsert(
        {
          lemma: normalizedSlug,
          normalized_key: normalizedSlug,
          url: response.url,
          html,
          fetched_at: now,
          updated_at: now,
        },
        { onConflict: 'normalized_key' },
      );

  if (upsertError) throw upsertError;

  return {
    cache_hit: false,
    html,
    article_url: articleUrl,
    final_url: response.url,
  };
}

// D10 12.11.2026 (tempo 3): page memo for one call. A page variant is loaded once
// per call; later uses get the same page as a cache hit (exactly what a separate
// call would have read from naob_article_cache), a missing variant fails the same
// way without asking NAOB again.
export type NaobArticle = Awaited<ReturnType<typeof fetchOrLoadNaobArticle>>;
export type NaobArticleMemo = Map<string, Promise<NaobArticle>>;

export async function loadNaobArticle(args: {
  supabase: ReturnType<typeof createClient<any>>;
  naobSlug: string;
  forceRefresh: boolean;
  freshSince?: string | null;
  memo?: NaobArticleMemo | null;
}): Promise<NaobArticle & { memo_hit?: boolean }> {
  if (!args.memo) return await fetchOrLoadNaobArticle(args);
  const key = normalizeKey(args.naobSlug);
  const known = args.memo.get(key);
  if (known) return { ...(await known), cache_hit: true, memo_hit: true };
  const pending = fetchOrLoadNaobArticle(args);
  args.memo.set(key, pending);
  return await pending;
}

export type NaobCoreInput = {
  supabase: ReturnType<typeof createClient<any>>;
  expressionLemma: string;
  naobSlug: string;
  sourceLemma: string | null;
  forceRefresh: boolean;
  updateCatalog: boolean;
  freshSince: string | null;
  articleMemo?: NaobArticleMemo | null;
};

// D10 12.11.2026 (finding 1): the two "no such page" errors of fetchOrLoadNaobArticle.
function isNaobPageMissing(err: unknown): boolean {
  const message = err instanceof Error ? err.message : String(err ?? '');
  return message.startsWith('NAOB fetch failed. status=404,') ||
    message.startsWith('NAOB redirected to search page.');
}

export type NaobCoreResult = { status: number; body: Record<string, unknown> };

function coreResult(body: Record<string, unknown>, status = 200): NaobCoreResult {
  return { status, body };
}

// Same steps, statuses and answers as the HTTP handler had (validation and the
// client stay in the handler). Errors keep the old 500 unhandled_exception answer.
export async function runNaobStructureExtraction(input: NaobCoreInput): Promise<NaobCoreResult> {
  const { supabase, expressionLemma, naobSlug, sourceLemma, forceRefresh, updateCatalog, freshSince } = input;
  try {
    const article = await loadNaobArticle({
      supabase,
      naobSlug,
      forceRefresh,
      freshSince,
      memo: input.articleMemo,
    });

    // ФИКС: gloss-экстрактор (парсинг uttrykksbetydning для всех выражений
    // статьи целиком) вызывается ЗДЕСЬ — сразу после того, как статья
    // реально зафетчена/закеширована, а не из job-orchestrator по одной
    // лексеме за раз. Причины:
    //   1. Полнота: naob-expression-batch-worker пробует несколько candidate
    //      slugs подряд (ta, ta_2, ta_3...), кешируя КАЖДЫЙ, даже неудачные
    //      попытки (update_catalog: false). Хук на уровне best_slug из
    //      job-orchestrator обработал бы только финально совпавший slug —
    //      остальные закешированные статьи (со своими глоссами) остались
    //      бы непропарсенными.
    //   2. Персистентный дедуп: article.cache_hit — это факт "контент этой
    //      статьи не менялся с прошлого раза", не зависящий от того, в
    //      рамках какого job'а/вызова мы сейчас находимся. In-memory Set
    //      внутри одного вызова job-orchestrator такой гарантии не даёт —
    //      статья "ta_2" будет перепарсена заново в СЛЕДУЮЩЕМ job'е, даже
    //      если она не изменилась.
    //
    // Запускается в фоне (EdgeRuntime.waitUntil), не блокируя основной
    // ответ этой функции — извлечение глосс не влияет на naob_status/
    // expression_catalog, которые вычисляются дальше в этом хендлере.
    //
    // Извлекает и сохраняет глоссы/синонимы из uttrykksbetydning для ВСЕХ
    // выражений статьи целиком (см. naob-synonym-extractor).
    const GLOSS_EXTRACTOR_FUNCTION_NAME = 'naob-synonym-extractor';

    // D10 12.11.2026 (tempo 3): a page reused inside one call (memo) was already
    // handed to the gloss extractor by its first use.
    if ((!article.cache_hit || forceRefresh) && !article.memo_hit) {
      EdgeRuntime.waitUntil(
        invokeFunction(GLOSS_EXTRACTOR_FUNCTION_NAME, {
          naob_slug: naobSlug,
          dry_run: false,
        }).catch((glossError) => {
          console.error(
            'naob-structure-extractor: gloss extraction failed for slug',
            naobSlug,
            safeStringify(glossError),
          );
        }),
      );
    }

    const detected = findExpressionInHtml(article.html, expressionLemma);
    const normalizedKey = unitIdentityKey(expressionLemma);

    const evidencePayload = {
      source: 'NAOB',
      evidence_type: 'naob_expression_structure',
      expression_lemma: expressionLemma,
      normalized_key: normalizedKey,
      source_lemma: sourceLemma,
      naob_slug: naobSlug,
      naob_url: article.final_url,
      naob_status: detected.naob_status,
      diagnostic_status: detected.diagnostic_status,
      found_in: detected.found_in,
      match_context: detected.match_context,
      cache_hit: article.cache_hit,
    };

    const { data: savedEvidence, error: evidenceError } = await supabase
      .from('naob_expression_evidence')
      .upsert(
        {
          expression_lemma: expressionLemma,
          normalized_key: normalizedKey,
          source_lemma: sourceLemma,
          naob_slug: naobSlug,
          naob_url: article.final_url,
          naob_status: detected.naob_status,
          found_in: detected.found_in,
          match_context: detected.match_context,
          evidence: evidencePayload,
          updated_at: new Date().toISOString(),
        },
        { onConflict: 'normalized_key,naob_slug' },
      )
      .select('id, expression_lemma, normalized_key, naob_slug, naob_status')
      .single();

    if (evidenceError) {
      return coreResult(
        {
          ok: false,
          stage: 'save_evidence',
          error: safeStringify(evidenceError),
          details: evidenceError,
        },
        500,
      );
    }

    let catalogUpdate = null;
    let jfRelations = null;

    if (updateCatalog) {
      const normalizedNaobStatus: NormalizedNaobStatus =
        detected.naob_status === 'not_found'
          ? 'not_listed'
          : detected.naob_status;

      // Writes only this source's own honest status.
      // expression_review_status is recomputed automatically by a DB
      // trigger (trg_expression_catalog_recompute_review_status) whenever
      // naob_status or ordbokene_status changes — not computed here.
      const { data, error } = await supabase
        .from('expression_catalog')
        .update({
          naob_status: normalizedNaobStatus,
          updated_at: new Date().toISOString(),
        })
        .eq('normalized_key', normalizedKey)
        .select(
          'id, lemma, normalized_key, naob_status, ordbokene_status, expression_review_status',
        )
        .maybeSingle();

      if (error) {
        return coreResult(
          {
            ok: false,
            stage: 'update_expression_catalog',
            error: safeStringify(error),
            details: error,
          },
          500,
        );
      }

      catalogUpdate = data;

      // Fire jf.-relation worker when expression was found in this article.
      // Only meaningful when naob_status !== 'not_found' — if the expression
      // wasn't in the article, its jf.-links have no relation to this expression.
      // expression_id comes from catalogUpdate.id (just updated above).
      if (
        catalogUpdate?.id &&
        detected.naob_status !== 'not_found'
      ) {
        try {
          const jfResult = await invokeFunction('naob-jf-relation-worker', {
            naob_slug: naobSlug,
            expression_id: catalogUpdate.id,
            dry_run: false,
          });

          jfRelations = {
            ok: jfResult.ok,
            status: jfResult.status,
            data: jfResult.data,
          };

          if (!jfResult.ok) {
            console.error(
              'naob-jf-relation-worker failed for',
              naobSlug,
              safeStringify(jfResult.data),
            );
          }
        } catch (jfError) { throwIfSourceDeferred();
          // jf-relation failure should not abort the main response —
          // catalog update already succeeded.
          console.error(
            'naob-jf-relation-worker threw for',
            naobSlug,
            safeStringify(jfError),
          );
          jfRelations = { ok: false, error: safeStringify(jfError) };
        }
      }
    }

    return coreResult({
      ok: true,
      expression_lemma: expressionLemma,
      normalized_key: normalizedKey,
      source_lemma: sourceLemma,
      naob_slug: naobSlug,
      naob_url: article.final_url,
      cache_hit: article.cache_hit,
      html_length: article.html.length,
      naob_status: detected.naob_status,
      diagnostic_status: detected.diagnostic_status,
      found_in: detected.found_in,
      match_context: detected.match_context,
      saved_evidence: savedEvidence,
      catalog_update: catalogUpdate,
      jf_relations: jfRelations,
      note:
        detected.diagnostic_status === 'expression_found_unstructured'
          ? 'Expression was found in page, but its NAOB block type could not be determined. Inspect match_context manually.'
          : detected.diagnostic_status === 'expression_not_found_in_article'
            ? 'Expression was not found in this NAOB article. The naob_slug may be wrong, or NAOB may not list this expression in the article.'
            : null,
    });
  } catch (err) { throwIfSourceDeferred();
    // D10 12.11.2026 (agreed, finding 1; Test-NaobSlugMiss_v1): NAOB has no page at
    // this address (404, or a redirect to its search page). That is the normal
    // answer for a candidate variant (ta_3, av_3, dage_2...), not a failure: it
    // was a 500 and filled the logs (227 of 462 extractor answers in ceb88be2).
    // Thrown only while loading the page, i.e. before any write; nothing is written.
    if (isNaobPageMissing(err)) {
      return coreResult({
        ok: true,
        expression_lemma: expressionLemma,
        normalized_key: unitIdentityKey(expressionLemma),
        source_lemma: sourceLemma,
        naob_slug: naobSlug,
        naob_status: null,
        diagnostic_status: 'slug_not_found',
        found_in: null,
        match_context: null,
        detail: safeStringify(err),
        note: 'NAOB has no page at this address (404 / search page). Not an error: the next candidate variant is tried.',
      });
    }
    return coreResult(
      {
        ok: false,
        stage: 'unhandled_exception',
        error: safeStringify(err),
        stack: err instanceof Error ? err.stack : null,
      },
      500,
    );
  }
}
