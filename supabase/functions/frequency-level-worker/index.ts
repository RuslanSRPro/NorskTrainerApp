// supabase/functions/frequency-level-worker/index.ts
// C-1119-05 (agreed 19.11.2026, CHANGELOG 19.11 "levels and frequency"): the frequency of the job's words and
// expressions from several corpora; the level is computed in the database from the stored frequencies
// (private.d10_entity_level_compute_v1, called by d10_frequency_record_v1).
//   * sources: NB N-gram API (newspapers 1990-2021, 1-3 words), Spraakbanken n-grams 1-6 words (Storage
//     freq-sources/sprakbanken/v1, one part per first word, frequency >= 20), the subtitle list
//     public.word_frequency_reference (words only)
//   * each entity once: queued after its analysis (d10_frequency_enqueue_job_v1), leased in pages, every leased
//     entity gets a result (frequencies or an error, retried up to 3 times)
//   * woken by pipeline-supervisor after a job and by pg_cron every 5 minutes (d10_frequency_tick_v1)
// Body: { reason?: string, job_id?: string, background?: boolean (default true) }

import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import {
  hasInternalSecretApiKey,
  hasInternalServiceAuthorization,
} from '../_shared/authoritative-morphology-v2/internal-authorization.ts';
import {
  expressionTerms, wordTerms, parseNbNgram, lookupExact, lookupPattern, partsOf, partName, zipfOf, SB_CORPUS_WORDS,
  type Heads, type Term,
} from './terms.ts';

declare const EdgeRuntime: { waitUntil(p: Promise<unknown>): void } | undefined;
// ONE page per call (an Edge Function has ~2 s of CPU per call); the worker wakes itself while work is pending
const LEASE_SIZE = 10;
const API_URL = 'https://api.nb.no/dhlab/nb_ngram/ngram/query';
const API_BATCH = 10;
const API_PAUSE_MS = 300;
const BUCKET = 'freq-sources';
const SB_PREFIX = 'sprakbanken/v2/';
// total of public.word_frequency_reference.frequency_raw (query 645, 19.11.2026); the list is cut at its top
// 55 000 words, so its scale is aligned to the API in the database (d10_subtitles_offset_v1)
const SUBTITLES_TOTAL = 49_522_940;
const BROKEN = /[?�]/;

type Item = { queue_id: number; kind: 'word' | 'expression'; id: string; lemma: string; pos: string | null;
  main_homograph: boolean | null; forms: string[] | null; first_verb_forms: Record<string, string[]> | null };
type SourceRow = { source: string; method: string; raw: number | null; ipm: number | null; zipf: number | null;
  terms: Array<{ t: string; n: number }> };

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json; charset=utf-8' } });
}
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

async function askApi(terms: string[]): Promise<Map<string, { ipm: number; raw: number }>> {
  const all = new Map<string, { ipm: number; raw: number }>();
  for (let i = 0; i < terms.length; i += API_BATCH) {
    const part = terms.slice(i, i + API_BATCH);
    const url = `${API_URL}?terms=${encodeURIComponent(part.join(','))}&corpus=avis`;
    const res = await fetch(url, { signal: AbortSignal.timeout(30_000) });
    if (!res.ok) throw new Error(`NB_NGRAM_HTTP_${res.status}`);
    for (const [k, v] of parseNbNgram(await res.json())) all.set(k, v);
    if (i + API_BATCH < terms.length) await sleep(API_PAUSE_MS);
  }
  return all;
}

let headsCache: Heads | null = null;
async function sbHeads(supabase: ReturnType<typeof createClient>): Promise<Heads> {
  if (headsCache) return headsCache;
  const { data, error } = await supabase.storage.from(BUCKET).download(SB_PREFIX + 'manifest.json');
  if (error || !data) throw new Error(`SPRAKBANKEN_MANIFEST: ${error?.message ?? 'no data'}`);
  const m = JSON.parse(await data.text());
  if (m?.version !== 2 || m?.shards !== 4096) throw new Error('SPRAKBANKEN_MANIFEST_VERSION');
  headsCache = (m.heads ?? {}) as Heads;
  return headsCache;
}

async function partText(supabase: ReturnType<typeof createClient>, n: number): Promise<string> {
  const { data, error } = await supabase.storage.from(BUCKET).download(SB_PREFIX + partName(n));
  if (error || !data) throw new Error(`SPRAKBANKEN_PART_${partName(n)}: ${error?.message ?? 'no data'}`);
  return await new Response(data.stream().pipeThrough(new DecompressionStream('gzip'))).text();
}

// Spraakbanken: each needed small part is read once; exact n-grams by indexOf, patterns by one line regex
async function askSprakbanken(supabase: ReturnType<typeof createClient>, terms: Term[]): Promise<Map<string, number>> {
  const heads = await sbHeads(supabase);
  const byPart = new Map<number, Term[]>();
  for (const t of terms) {
    if (!t.sb || !t.first || t.tokens > 6) continue;
    for (const n of partsOf(t, heads)) byPart.set(n, [...(byPart.get(n) ?? []), t]);
  }
  const counts = new Map<string, number>();
  const parts = [...byPart.keys()];
  for (let i = 0; i < parts.length; i += 8) {            // 8 downloads at a time
    const texts = await Promise.all(parts.slice(i, i + 8).map((n) => partText(supabase, n)));
    texts.forEach((text, j) => {
      for (const t of byPart.get(parts[i + j])!) {
        const n = t.text ? lookupExact(text, t.text) : lookupPattern(text, t.pattern!);
        if (n) counts.set(t.key, (counts.get(t.key) ?? 0) + n);
      }
    });
  }
  return counts;
}

async function askSubtitles(supabase: ReturnType<typeof createClient>, words: string[]): Promise<Map<string, number>> {
  const out = new Map<string, number>();
  for (let i = 0; i < words.length; i += 200) {
    const { data, error } = await supabase.from('word_frequency_reference')
      .select('normalized_word, frequency_raw').in('normalized_word', words.slice(i, i + 200));
    if (error) throw new Error(`SUBTITLES_READ: ${error.message}`);
    for (const r of data ?? []) {
      const w = String(r.normalized_word ?? '').toLowerCase();
      if (!w || BROKEN.test(w)) continue;
      out.set(w, (out.get(w) ?? 0) + Number(r.frequency_raw ?? 0));
    }
  }
  return out;
}

const top = (terms: Array<{ t: string; n: number }>) => terms.sort((a, b) => b.n - a.n).slice(0, 30);
const round = (x: number) => Math.round(x * 10000) / 10000;

async function measurePage(supabase: ReturnType<typeof createClient>, items: Item[]) {
  const termsOf = new Map<number, Term[]>();
  for (const it of items) {
    termsOf.set(it.queue_id, it.kind === 'word' ? wordTerms(it.lemma, it.forms ?? [])
      : expressionTerms(it.lemma, it.first_verb_forms ?? {}));
  }
  const allTerms = [...termsOf.values()].flat();
  const apiTerms = [...new Set(allTerms.filter((t) => t.api && t.text).map((t) => t.text!))];
  const subWords = [...new Set(items.filter((i) => i.kind === 'word').flatMap((i) => termsOf.get(i.queue_id)!.map((t) => t.text!)))];
  const uniqueTerms = [...new Map(allTerms.map((t) => [t.key, t])).values()];
  const [api, sb, subs] = await Promise.all([
    apiTerms.length ? askApi(apiTerms) : Promise.resolve(new Map()),
    askSprakbanken(supabase, uniqueTerms),
    subWords.length ? askSubtitles(supabase, subWords) : Promise.resolve(new Map<string, number>()),
  ]);

  return items.map((it) => {
    const terms = termsOf.get(it.queue_id)!;
    const sources: SourceRow[] = [];
    const formsMethod = it.kind === 'word' ? ((it.forms ?? []).length ? 'forms' : 'lemma_only')
      : (terms.some((t) => t.pattern) ? 'pattern' : 'forms');
    // NB API
    const apiUse = terms.filter((t) => t.api && t.text);
    if (!apiUse.length) sources.push({ source: 'nb_ngram_avis', method: 'not_measurable', raw: null, ipm: null, zipf: null, terms: [] });
    else {
      let ipm = 0, raw = 0; const tl: Array<{ t: string; n: number }> = [];
      for (const t of apiUse) { const v = api.get(t.text!); if (v) { ipm += v.ipm; raw += v.raw; tl.push({ t: t.text!, n: v.raw }); } }
      sources.push({ source: 'nb_ngram_avis', method: formsMethod === 'pattern' ? 'forms' : formsMethod,
        raw, ipm: round(ipm), zipf: zipfOf(ipm), terms: top(tl) });
    }
    // Spraakbanken
    const sbUse = terms.filter((t) => t.sb && t.first && t.tokens <= 6);
    if (!sbUse.length) sources.push({ source: 'sprakbanken_v1', method: 'not_measurable', raw: null, ipm: null, zipf: null, terms: [] });
    else {
      let raw = 0; const tl: Array<{ t: string; n: number }> = [];
      for (const t of sbUse) { const n = sb.get(t.key) ?? 0; if (n) { raw += n; tl.push({ t: t.text ?? t.key, n }); } }
      const ipm = raw / SB_CORPUS_WORDS * 1e6;
      sources.push({ source: 'sprakbanken_v1', method: sbUse.some((t) => t.pattern) ? 'pattern' : formsMethod === 'pattern' ? 'forms' : formsMethod,
        raw, ipm: round(ipm), zipf: zipfOf(ipm), terms: top(tl) });
    }
    // subtitles (words only)
    if (it.kind === 'word') {
      let raw = 0; const tl: Array<{ t: string; n: number }> = [];
      for (const t of terms) { const n = subs.get(t.text!) ?? 0; if (n) { raw += n; tl.push({ t: t.text!, n }); } }
      const ipm = raw / SUBTITLES_TOTAL * 1e6;
      sources.push({ source: 'opensubtitles_2018', method: formsMethod, raw, ipm: round(ipm), zipf: zipfOf(ipm), terms: top(tl) });
    }
    return { queue_id: it.queue_id, kind: it.kind, id: it.id, sources };
  });
}

async function wakeSelf(): Promise<void> {
  const key = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
  await fetch(`${Deno.env.get('SUPABASE_URL')}/functions/v1/frequency-level-worker`, {
    method: 'POST', headers: { Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ reason: 'continue' }), signal: AbortSignal.timeout(10_000),
  }).catch((e) => console.warn('[frequency-level-worker] wake failed', e instanceof Error ? e.message : String(e)));
}

async function run(jobId: string | null): Promise<Record<string, unknown>> {
  const supabase = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
    { auth: { persistSession: false } });
  const started = Date.now();
  const summary = { enqueued: 0, items: 0, done: 0, failed: 0, pending: 0, errors: [] as string[] };
  if (jobId) {
    const { data, error } = await supabase.rpc('d10_frequency_enqueue_job_v1', { p_job_id: jobId });
    if (error) summary.errors.push(`enqueue: ${error.message}`); else summary.enqueued = Number(data ?? 0);
  }
  const { data, error } = await supabase.rpc('d10_frequency_lease_v1', { p_limit: LEASE_SIZE, p_job_id: jobId });
  if (error) summary.errors.push(`lease: ${error.message}`);
  const items = (Array.isArray(data?.items) ? data.items : []) as Item[];
  if (items.length) {
    let results: unknown[];
    try {
      results = await measurePage(supabase, items);
    } catch (e) {
      const msg = (e instanceof Error ? e.message : String(e)).slice(0, 300);
      summary.errors.push(msg);
      results = items.map((it) => ({ queue_id: it.queue_id, kind: it.kind, id: it.id, error: msg }));
    }
    const { data: rec, error: recError } = await supabase.rpc('d10_frequency_record_v1', { p_results: results });
    if (recError) summary.errors.push(`record: ${recError.message}`);
    summary.items = items.length; summary.done = Number(rec?.done ?? 0); summary.failed = Number(rec?.failed ?? 0);
    const { data: left } = await supabase.rpc('d10_frequency_pending_v1');
    summary.pending = Number(left ?? 0);
    // the next page in a new call (fresh CPU budget); a failed page waits for pg_cron instead of looping
    if (summary.pending > 0 && summary.failed < items.length) await wakeSelf();
  }
  console.log('[frequency-level-worker]', JSON.stringify({ job_id: jobId, ...summary, ms: Date.now() - started }));
  return { ...summary, ms: Date.now() - started };
}

Deno.serve(async (request: Request) => {
  if (request.method !== 'POST') return json({ ok: false, error: 'Use POST' }, 405);
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
  if (!hasInternalSecretApiKey(request.headers.get('apikey'), Deno.env.get('SUPABASE_SECRET_KEYS')) &&
      !hasInternalServiceAuthorization(request.headers.get('authorization'), serviceRoleKey)) {
    return json({ ok: false, error: 'INTERNAL_SERVICE_AUTH_REQUIRED' }, 403);
  }
  const body = await request.json().catch(() => ({}));
  const jobId = typeof body?.job_id === 'string' && /^[0-9a-f-]{36}$/i.test(body.job_id) ? body.job_id : null;
  if (body?.background === false || typeof EdgeRuntime === 'undefined') {
    return json({ ok: true, ...(await run(jobId)) });
  }
  EdgeRuntime.waitUntil(run(jobId).catch((e) => console.error('[frequency-level-worker] failed', e)));
  return json({ ok: true, started: true, background: true });
});
