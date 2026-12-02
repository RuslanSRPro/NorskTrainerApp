import { sourceFetch, sourceHandler, throwIfSourceDeferred } from '../_shared/source-request.ts';
// supabase/functions/naob-family-expressions-worker/index.ts
// D10 07.11.2026 (agreed, D10_naob_family_v1): family 360 of a verb from NAOB.
// C-1118-05 (agreed 18.11.2026): of a NOUN too - the NAOB articles of the card's own part of speech (verb ->
// "verb" as before, noun -> "substantiv"); for a noun every «uttrykk» of its article
// is bound (d10_naob_family_bind_v3), not only expressions starting with the lemma; a «se ...» reference of
// any of its expressions is followed. NAOB label «ordtak» -> category proverb (v3). Binding via v4 (= v2 over v3).
// Called by job-orchestrator at the start of the job (dictionary step), once per verb:
//   1. NAOB search -> the articles "verb" with exactly this headword (fare -> the verb, not
//      the noun fare_2; the same rule as naob-forms-worker);
//   2. each article into naob_article_cache (if missing);
//   3. naob-synonym-extractor -> naob_expression_glosses (the expressions of the article);
//   4. d10_naob_family_bind_v1 -> new expressions into the catalog + bindings to the verb.
// Body: { lexeme_id: string, lemma: string }
// Answer: { ok, status, slugs, bind } ; ok=false only for a retryable failure.
// D10_naob_family_v2 (07.11.2026): when the search page gives no verb entry (gripe:
// one hit, NAOB shows the article instead of a list), the articles lemma, lemma_1 ...
// lemma_4 are checked directly: headword = lemma and part of speech "verb".
// D10_naob_reference_v1 (09.11.2026): an expression NAOB only refers elsewhere ("se vask") -> the referenced
// article is cached and extracted too, so the bind takes its direct definition. At most REF_FETCHES_PER_CALL
// articles are fetched from NAOB per call; while some remain the answer is status 'partial' (the step comes back).
// D10_naob_reference_v2 (10.11.2026): gå took 62 min and ended with a statement timeout. Every partial pass
// re-extracted the verb's own (huge) articles and every referenced article again, and a reference to an article
// NAOB does not have was tried on every pass. Now naob_extraction_log_v1 records what is done: the verb's
// articles are not re-extracted within 24 h (the passes of one job), a referenced article (or a missing one)
// is not processed again within 30 days, and a pass stops taking new work after REF_BUDGET_MS.

import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import {
  hasInternalSecretApiKey,
  hasInternalServiceAuthorization,
} from '../_shared/authoritative-morphology-v2/internal-authorization.ts';
import { normalizeWord, parseNaobArticle, parseNaobSearch } from '../_shared/d10-naob-forms.ts';

const NAOB = 'https://naob.no';
const FETCH_TIMEOUT_MS = 8_000;
const EXTRACTOR_TIMEOUT_MS = 15_000;
const MAX_ARTICLES = 4;
const REF_FETCHES_PER_CALL = 6;
const REF_BUDGET_MS = 18_000;

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json; charset=utf-8' },
  });
}

async function fetchText(url: string): Promise<string> {
  const response = await sourceFetch(url, {
    headers: { Accept: 'text/html,application/xhtml+xml', 'Accept-Language': 'nb,no;q=0.9' },
    signal: AbortSignal.timeout(FETCH_TIMEOUT_MS),
  });
  if (!response.ok) throw new Error(`NAOB_HTTP_${response.status}:${url}`);
  return await response.text();
}

function decodeSlug(slug: string): string {
  try {
    return decodeURIComponent(slug);
  } catch { throwIfSourceDeferred();
    return slug;
  }
}

// The article HTML from naob_article_cache, or fetched from NAOB and cached.
// null = NAOB has no such article (404).
// D10 13.11.2026 (C-1113-11, Audit rebuilds the family): with freshSince (start of the job, rule D15) a cached
// page counts only if it was fetched within this analysis; an older page is fetched again once. Without
// freshSince (old callers) any cached page is used, as before.
async function articleHtml(supabase: ReturnType<typeof createClient>, slug: string,
  freshSince: string | null = null): Promise<string | null> {
  const key = slug.toLowerCase();
  const { data: cached, error: cacheError } = await supabase
    .from('naob_article_cache').select('html, fetched_at').eq('normalized_key', key).maybeSingle();
  if (cacheError) throw new Error(`CACHE_LOOKUP_FAILED:${cacheError.message}`);
  if (cached?.html && isFresh(cached.fetched_at, freshSince)) return String(cached.html);
  const url = `${NAOB}/ordbok/${encodeURIComponent(slug)}`;
  const response = await sourceFetch(url, {
    headers: { Accept: 'text/html,application/xhtml+xml', 'Accept-Language': 'nb,no;q=0.9' },
    signal: AbortSignal.timeout(FETCH_TIMEOUT_MS),
  });
  if (response.status === 404) return null;
  if (!response.ok) throw new Error(`NAOB_HTTP_${response.status}:${url}`);
  const html = await response.text();
  if (parseNaobArticle(html).status === 'no_article') return null;
  const now = new Date().toISOString();
  const { error: saveError } = await supabase.from('naob_article_cache').upsert(
    { lemma: key, normalized_key: key, url, html, fetched_at: now, updated_at: now },
    { onConflict: 'normalized_key' },
  );
  if (saveError) throw new Error(`CACHE_SAVE_FAILED:${saveError.message}`);
  return html;
}

function isFresh(fetchedAt: unknown, freshSince: string | null): boolean {
  if (!freshSince) return true;
  const at = Date.parse(String(fetchedAt ?? ''));
  return Number.isFinite(at) && at >= Date.parse(freshSince);
}

// D10_naob_reference_v2: what was already extracted (or found missing) within the last `hours`.
// C-1113-11: with freshSince only what was extracted within this analysis counts (passes of one job).
async function extractionLog(supabase: ReturnType<typeof createClient>, kind: string, slugs: string[],
  hours: number, freshSince: string | null = null): Promise<Set<string>> {
  if (!slugs.length) return new Set();
  const since = freshSince ?? new Date(Date.now() - hours * 3_600_000).toISOString();
  const { data, error } = await supabase.from('naob_extraction_log_v1').select('slug')
    .eq('kind', kind).in('slug', slugs).gte('checked_at', since);
  if (error) throw new Error(`EXTRACTION_LOG_READ_FAILED:${error.message}`);
  return new Set((data ?? []).map((r: { slug: string }) => r.slug));
}

async function logExtraction(supabase: ReturnType<typeof createClient>, kind: string, slug: string,
  status: 'extracted' | 'missing'): Promise<void> {
  const { error } = await supabase.from('naob_extraction_log_v1').upsert(
    { kind, slug, status, checked_at: new Date().toISOString() }, { onConflict: 'kind,slug' });
  if (error) throw new Error(`EXTRACTION_LOG_SAVE_FAILED:${error.message}`);
}

// D10 11.11.2026: NAOB articles of a homograph card, chosen by the card's own forms. null = no homograph group.
async function selectHomographSlugs(supabase: ReturnType<typeof createClient>, lexemeId: string, lemma: string,
  slugs: string[], freshSince: string | null = null): Promise<{ slugs: string[]; detail: Record<string, unknown> } | null> {
  const { data: card, error: cardError } = await supabase.from('lexemes').select('pos').eq('id', lexemeId).single();
  if (cardError) throw new Error(`HOMOGRAPH_CARD_READ_FAILED:${cardError.message}`);
  const { data: siblings, error: sibError } = await supabase.from('lexemes').select('id')
    .eq('lemma', lemma).eq('pos', card?.pos ?? 'verb').neq('id', lexemeId);
  if (sibError) throw new Error(`HOMOGRAPH_SIBLINGS_READ_FAILED:${sibError.message}`);
  if (!(siblings ?? []).length) return null;
  const ids = [lexemeId, ...(siblings ?? []).map((r: { id: string }) => r.id)];
  const { data: forms, error: formsError } = await supabase.from('lexeme_form_display_v2')
    .select('lexeme_id, primary_values, alternative_values').in('lexeme_id', ids).eq('dictionary_code', 'bm');
  if (formsError) throw new Error(`HOMOGRAPH_FORMS_READ_FAILED:${formsError.message}`);
  const formsOf = (id: string) => new Set((forms ?? []).filter((f: any) => f.lexeme_id === id)
    .flatMap((f: any) => [...(f.primary_values ?? []), ...(f.alternative_values ?? [])])
    .map((v: unknown) => String(v ?? '').trim().toLowerCase()).filter(Boolean));
  const own = formsOf(lexemeId);
  const siblingForms = new Set(ids.slice(1).flatMap((id) => [...formsOf(id)]));
  const ownOnly = [...own].filter((v) => !siblingForms.has(v));
  const siblingOnly = [...siblingForms].filter((v) => !own.has(v));
  const kept: string[] = [];
  const checked: Record<string, unknown>[] = [];
  for (const slug of slugs) {
    const html = await articleHtml(supabase, slug, freshSince);
    const articleForms = new Set((html ? parseNaobArticle(html).forms : [])
      .flatMap((f) => [...f.primary_values, ...f.alternative_values])
      .map((v) => String(v ?? '').trim().toLowerCase()).filter(Boolean));
    const ownHit = ownOnly.filter((v) => articleForms.has(v));
    const siblingHit = siblingOnly.filter((v) => articleForms.has(v));
    const keep = ownHit.length > 0 && siblingHit.length === 0;
    if (keep) kept.push(slug);
    checked.push({ slug, keep, own_forms_hit: ownHit, sibling_forms_hit: siblingHit });
  }
  return { slugs: kept, detail: { own_only_forms: ownOnly, sibling_only_forms: siblingOnly, checked } };
}

Deno.serve(sourceHandler(async (request: Request) => {
  if (request.method !== 'POST') return json({ ok: false, error: 'Use POST' }, 405);
  const supabaseUrl = Deno.env.get('SUPABASE_URL') ?? '';
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
  if (!hasInternalSecretApiKey(request.headers.get('apikey'), Deno.env.get('SUPABASE_SECRET_KEYS')) &&
      !hasInternalServiceAuthorization(request.headers.get('authorization'), serviceRoleKey)) {
    return json({ ok: false, error: 'INTERNAL_SERVICE_AUTH_REQUIRED' }, 403);
  }
  const body = await request.json().catch(() => ({}));
  const lexemeId = typeof body?.lexeme_id === 'string' ? body.lexeme_id : '';
  // C-1113-11: start of the job (rule D15) — pages and extractions older than this are redone once.
  const freshSinceRaw = typeof body?.fresh_since === 'string' ? body.fresh_since : '';
  const freshSince = freshSinceRaw && Number.isFinite(Date.parse(freshSinceRaw)) ? freshSinceRaw : null;
  const lemma = normalizeWord(typeof body?.lemma === 'string' ? body.lemma : '');
  if (!/^[0-9a-f-]{36}$/i.test(lexemeId) || !lemma) {
    return json({ ok: false, error: 'LEXEME_ID_AND_LEMMA_REQUIRED' }, 400);
  }
  const supabase = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  try {
    // C-1118-05: the card's part of speech decides which NAOB articles are taken (a card that is not a noun is
    // handled as a verb, as before 18.11)
    const { data: rootCard, error: rootCardError } = await supabase.from('lexemes').select('pos').eq('id', lexemeId).single();
    if (rootCardError) throw new Error(`ROOT_CARD_READ_FAILED:${rootCardError.message}`);
    // C-1201-18 (decided 02.12.2026): an adjective root takes its NAOB articles "adjektiv" and every «uttrykk» of
    // them, as a noun (d10_naob_family_bind_v3 decides the members the same way)
    const rootPos: 'verb' | 'noun' | 'adjective' = rootCard?.pos === 'noun' ? 'noun'
      : rootCard?.pos === 'adjective' ? 'adjective' : 'verb';
    const naobLabel = rootPos === 'noun' ? 'substantiv' : rootPos === 'adjective' ? 'adjektiv' : 'verb';
    const naobPosOk = (pos: string | null | undefined): boolean => {
      const p = String(pos ?? '').toLowerCase();
      return rootPos === 'verb' ? p.startsWith('verb') : p === naobLabel || p.startsWith(naobLabel + ' ');
    };
    // 1. articles of this headword and part of speech
    const searchHtml = await fetchText(`${NAOB}/s%C3%B8k?q=${encodeURIComponent(lemma)}`);
    const listing = parseNaobSearch(searchHtml);
    let slugs = listing.entries
      .filter((e) => e.headword === lemma && naobPosOk(e.pos))
      .map((e) => decodeSlug(e.slug))
      .slice(0, MAX_ARTICLES);
    let found = 'search';
    if (!slugs.length) {
      found = 'direct';
      slugs = [];
      for (const slug of [lemma, `${lemma}_1`, `${lemma}_2`, `${lemma}_3`, `${lemma}_4`]) {
        const html = await articleHtml(supabase, slug, freshSince);
        if (!html) continue;
        const article = parseNaobArticle(html);
        if (article.headword === lemma && naobPosOk(article.pos)) slugs.push(slug);
        if (slugs.length >= MAX_ARTICLES) break;
      }
    }
    if (!slugs.length) {
      return json({ ok: true, status: `no_naob_${rootPos}_article`, slugs: [],
        search_entries: listing.entries.slice(0, 10) });
    }

    // D10 11.11.2026 (agreed after 460): a verb with homograph cards (hete "be called" / hete II "heat") took the
    // expressions of ALL NAOB verb articles of the headword, so "hete opp" landed on "be called". Now only the NAOB
    // articles whose forms match THIS card's own forms (forms the sibling cards do not have) are used; no match ->
    // no NAOB family for this card (its Ordbøkene sub-article family, exact by article, is unchanged).
    const homograph = await selectHomographSlugs(supabase, lexemeId, lemma, slugs, freshSince);
    if (homograph) {
      slugs = homograph.slugs;
      if (!slugs.length) {
        // C-1113-13: within an Audit the fresh pages show no NAOB article of THIS card -> its old NAOB bindings go
        let bind: unknown = null;
        if (freshSince) {
          const { data: pruneBind, error: pruneBindError } = await supabase.rpc('d10_naob_family_bind_v4', {
            p_root_lexeme_id: lexemeId, p_slugs: [], p_prune: true,
          });
          if (pruneBindError) throw new Error(`BIND_FAILED:${pruneBindError.message}`);
          bind = pruneBind;
        }
        return json({ ok: true, status: 'homograph_no_naob_match', slugs: [], homograph: homograph.detail, bind,
          fresh_since: freshSince });
      }
    }

    // 2 + 3. cache + expressions of every article (not again within 24 h: the passes of one job;
    // with fresh_since: not again within this analysis)
    const rootLog = await extractionLog(supabase, 'root', slugs.map((s) => s.toLowerCase()), 24, freshSince);
    for (const slug of slugs) {
      const key = slug.toLowerCase();
      if (rootLog.has(key)) continue;
      if (!(await articleHtml(supabase, slug, freshSince))) throw new Error(`NAOB_ARTICLE_MISSING:${slug}`);
      const extractor = await sourceFetch(`${supabaseUrl}/functions/v1/naob-synonym-extractor`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${serviceRoleKey}`, 'Content-Type': 'application/json' },
        // C-1113-12: within an Audit (fresh_since) the extractor also removes glosses the page no longer has
        body: JSON.stringify({ naob_slug: key, dry_run: false, prune_stale: Boolean(freshSince) }),
        signal: AbortSignal.timeout(EXTRACTOR_TIMEOUT_MS),
      });
      const extracted = await extractor.json().catch(() => null);
      if (!extractor.ok || extracted?.ok === false) {
        throw new Error(`EXTRACTOR_FAILED:${extractor.status}:${JSON.stringify(extracted).slice(0, 300)}`);
      }
      await logExtraction(supabase, 'root', key, 'extracted');
    }

    // 3b. referenced articles ("se vask" -> vask): cached + extracted, a few per call
    const started = Date.now();
    const keys = slugs.map((s) => s.toLowerCase());
    const { data: refs, error: refsError } = await supabase.from('naob_expression_glosses')
      .select('expression_lemma, gloss_text').in('naob_slug', keys).eq('gloss_type', 'reference');
    if (refsError) throw new Error(`REFS_LOAD_FAILED:${refsError.message}`);
    const targets = new Set<string>();
    for (const r of refs ?? []) {
      const expr = normalizeWord(String(r.expression_lemma ?? ''));
      // C-1118-05: a noun's expression need not start with the noun («ha blod på hendene»)
      if (rootPos === 'verb' && !expr.startsWith(lemma + ' ')) continue;
      const m = String(r.gloss_text ?? '').match(/^\s*se\s+([^,;()]+)/i);
      if (!m) continue;
      const words = m[1].trim().toLowerCase().split(/\s+/).filter((w) => /^[a-zæøåé-]+$/.test(w));
      const target = words[words.length - 1];
      if (target && target !== lemma && target.length > 1) targets.add(target);
    }
    let fetched = 0;
    let remaining = 0;
    let extracted = 0;
    let skipped = 0;
    // one query for all targets: referenced articles processed (or missing) within 30 days are skipped
    const refLog = await extractionLog(supabase, 'reference', [...targets], 24 * 30, freshSince);
    for (const target of targets) {
      if (refLog.has(target)) { skipped++; continue; }
      if (Date.now() - started > REF_BUDGET_MS) { remaining++; continue; }
      const candidates = [target, `${target}_1`, `${target}_2`, `${target}_3`];
      const { data: cachedRows, error: cachedError } = await supabase.from('naob_article_cache')
        .select('normalized_key, fetched_at').in('normalized_key', candidates);
      if (cachedError) throw new Error(`CACHE_LOOKUP_FAILED:${cachedError.message}`);
      const needsFetch = (cachedRows ?? []).filter((r: { fetched_at?: unknown }) =>
        isFresh(r.fetched_at, freshSince)).length === 0;
      if (needsFetch && fetched >= REF_FETCHES_PER_CALL) {
        remaining++;
        continue;
      }
      let complete = true;
      let found = 0;
      for (const slug of candidates) {
        const html = await articleHtml(supabase, slug, freshSince);
        if (!html) {
          if (slug !== target) break; // target_1 missing -> no more homographs
          continue;
        }
        found++;
        const ex = await sourceFetch(`${supabaseUrl}/functions/v1/naob-synonym-extractor`, {
          method: 'POST',
          headers: { Authorization: `Bearer ${serviceRoleKey}`, 'Content-Type': 'application/json' },
          body: JSON.stringify({ naob_slug: slug, dry_run: false, prune_stale: Boolean(freshSince) }),
          signal: AbortSignal.timeout(EXTRACTOR_TIMEOUT_MS),
        });
        if (ex.ok) extracted++; else complete = false;
      }
      if (needsFetch) fetched++;
      // a failed extraction is tried again on a later pass; done or missing is remembered
      if (complete) await logExtraction(supabase, 'reference', target, found ? 'extracted' : 'missing');
    }

    // 4. catalog + bindings
    // C-1113-13 (M010): v2 = v1 + within an Audit (fresh_since) the card's NAOB bindings this call did not confirm
    // are removed (Ordbøkene bindings untouched). Only on a complete pass: a partial pass (references left) does not prune.
    const { data: bind, error: bindError } = await supabase.rpc('d10_naob_family_bind_v4', {
      p_root_lexeme_id: lexemeId,
      p_slugs: slugs.map((s) => s.toLowerCase()),
      p_prune: Boolean(freshSince) && remaining === 0,
    });
    if (bindError) throw new Error(`BIND_FAILED:${bindError.message}`);
    return json({ ok: true, status: remaining > 0 ? 'partial' : 'bound', found, slugs, bind, fresh_since: freshSince,
      references: { targets: targets.size, fetched, extracted, skipped, remaining } });
  } catch (error) { throwIfSourceDeferred();
    return json({ ok: false, status: 'retry', error: error instanceof Error ? error.message : String(error) }, 200);
  }
}));
