// supabase/functions/ai-review-experiment/index.ts
// C-1207-07 (decided 08.12.2026, quality v4): the review experiment. Runs the pipeline's own expression review
// (reviewExpressions, the same prompt and code checks) on FIXED inputs with a reviewer from a closed list, and returns
// every verdict with its tokens and time. No database client: nothing can be written here
// (C-1217-14: only a place of the project's limit of high reviews is taken and given back, see leaseRpc). Nothing is generated.
// Only a call with this project's secret key (or the legacy service role key) is accepted (the AI costs money).
// Body: { variant: <key of VARIANTS>, repeats: 1..3, batch_size: 1..5, dry_run?: boolean,
//         only?: [case ids], first_repeat?: 1..3 (the number of the first repeat: the order seed), cases: [{ id, group, input: { lemma, pos, context (string), missing, answer } }] (at most 30) }
// dry_run: only the code checks before the model (sourceSenseError) - no AI call.
import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import { reviewExpressions, type ReviewRunOptions } from '../ai-enrichment-worker/expression-ai.ts';
import { leaseStore, withAiLeases } from '../ai-enrichment-worker/ai-lease.ts';
import { reviewGenerated, sourceSenseError } from '../ai-enrichment-worker/pos-sense-guard.ts';
import { newAiUsageScope, withAiUsage } from '../ai-enrichment-worker/ai-usage.ts';
import { judgeLexinSense, lexinCaseError, lexinPrompt, LEXIN_SENSE_VERSION } from './lexin-sense.ts';
import { judgeLexinPartition, partitionCaseError, partitionPrompt, LEXIN_PARTITION_VERSION } from './lexin-partition.ts';   // C-1218-31
import { hasInternalSecretApiKey, hasInternalServiceAuthorization } from '../_shared/authoritative-morphology-v2/internal-authorization.ts';

const VARIANTS: Record<string, Omit<ReviewRunOptions, 'onUsage'>> = {
  'luna-low': { provider: 'openai', model: 'gpt-6-luna', effort: 'low' },
  'luna-medium': { provider: 'openai', model: 'gpt-6-luna', effort: 'medium' },
  'luna-high': { provider: 'openai', model: 'gpt-6-luna', effort: 'high' },
  // gemini-2.5-pro answered 404 on 08.12.2026 (retired); the current Pro is a preview, the current stable is Flash
  'gemini-3.1-pro': { provider: 'gemini', model: 'gemini-3.1-pro-preview' },
  'gemini-3.7-flash': { provider: 'gemini', model: 'gemini-3.7-flash' },
};
// C-1218-06: the review of WORDS (reviewGenerated, the prompt and the code checks of the pipeline) with each of its two reviewers.
// One call per batch, no retry; the raw answer of the model is returned for the audit.
const WORD_VARIANTS: Record<string, 'gemini' | 'openai'> = { 'word-gemini': 'gemini', 'word-luna': 'openai', 'word-luna-evidence': 'openai', 'word-luna-medium': 'openai', 'word-luna-exact': 'openai' };   // evidence = C-1218-09 / 12 / 13, example-check.ts; medium = C-1218-14; exact = C-1218-15
async function runWords(variant: string, cases: any[], batchSize: number, repeat: number): Promise<Response> {
  const results: any[] = [], calls: any[] = [], order = shuffled(cases, repeat);
  for (let at = 0; at < order.length; at += batchSize) {
    const batch = order.slice(at, at + batchSize), usage = newAiUsageScope(), evidence = new Map<number, any>();
    let raw: unknown = null, error: string | null = null, decisions = new Map<number, string | null>();
    const note = (ref: number, e: Record<string, unknown>) => { evidence.set(ref, e); };
    try {
      decisions = await withAiUsage(usage, () => reviewGenerated(batch.map((c: any, ref: number) => ({ ref, lemma: c.input.lemma, pos: c.input.pos,
        context: c.input.context, missing: c.input.missing, answer: c.input.answer })), note, note, WORD_VARIANTS[variant], (a) => { raw = a; }, variant === 'word-luna-evidence',
        variant === 'word-luna-medium' ? { effort: 'medium', exact: true } : variant === 'word-luna-exact' ? { exact: true } : {}));
    } catch (e) { error = e instanceof Error ? e.message.slice(0, 300) : String(e).slice(0, 300); }
    calls.push({ repeat, cases: batch.map((c: any) => c.id), usage: usage.rows, error, raw });
    batch.forEach((c: any, ref: number) => { const e = evidence.get(ref), d = decisions.get(ref);
      results.push({ id: c.id, repeat, outcome: error ? 'call_failed' : d === null ? 'accepted' : e?.stage === 'review_protocol' || d === undefined ? 'no_verdict' : 'refused',
        decision: error ? `CALL_FAILED: ${error}` : d ?? null, stage: e?.stage ?? null, reason: e?.reason ?? null, expected: e?.review_notes?.expected_equivalents ?? null,
        refusal_kind: e?.review_notes?.refusal_kind ?? null, translation_supported: e?.translation_supported ?? null, example_supported: e?.example_supported ?? null,
        translation_quality: e?.translation_quality ?? null, highlights: e?.highlight_checks ?? null, highlight_status: e?.highlight_review?.status ?? null, example_check: e?.example_check ?? null }); });
  }
  return json({ ok: true, variant, batch_size: batchSize, results, calls });
}
// C-1218-23: the Lexin sense check (lexin-sense.ts). One case per call, the order of the two entries is set by the caller
// (input.swap), the repeat number is only echoed. dry_run: the code checks and the size of each prompt, no AI call.
async function runLexin(body: any): Promise<Response> {
  const cases = Array.isArray(body?.cases) ? body.cases : null;
  if (!cases || cases.length < 1 || cases.length > 30) return json({ ok: false, error: 'INVALID_REQUEST' }, 400);
  for (const c of cases) { const e = lexinCaseError(c); if (e) return json({ ok: false, error: e, id: c?.id ?? null }, 400); }
  const repeat = Number(body?.repeat ?? 1);
  if (body.dry_run === true) return json({ ok: true, dry_run: true, version: LEXIN_SENSE_VERSION,
    checks: cases.map((c: any) => ({ id: c.id, source_error: null, prompt_chars: lexinPrompt(c).length })) });
  const results: any[] = [], calls: any[] = [];
  for (const c of cases) {
    const usage = newAiUsageScope(); let raw: unknown = null, error: string | null = null, out: Awaited<ReturnType<typeof judgeLexinSense>> | null = null;
    try { out = await withAiUsage(usage, () => judgeLexinSense(c, (a) => { raw = a; })); }
    catch (e) { error = e instanceof Error ? e.message.slice(0, 300) : String(e).slice(0, 300); }
    calls.push({ repeat, cases: [c.id], usage: usage.rows, error, raw });
    results.push({ id: c.id, repeat, swap: c.input.swap === true, outcome: error ? 'call_failed' : out?.verdict ? 'verdict' : 'no_verdict',
      protocol: out?.protocol ?? null, ...(out?.verdict ?? {}) });
  }
  return json({ ok: true, variant: 'lexin-sense', version: LEXIN_SENSE_VERSION, results, calls });
}
// C-1218-31: step A, the split of one Lexin group into learning meanings (lexin-partition.ts). One case per call; the order of the
// variants is set by the caller (input.order), the repeat number is only echoed. dry_run: the code checks and the prompt, no AI call.
async function runPartition(body: any): Promise<Response> {
  const cases = Array.isArray(body?.cases) ? body.cases : null;
  if (!cases || cases.length < 1 || cases.length > 30) return json({ ok: false, error: 'INVALID_REQUEST' }, 400);
  for (const c of cases) { const e = partitionCaseError(c); if (e) return json({ ok: false, error: e, id: c?.id ?? null }, 400); }
  const repeat = Number(body?.repeat ?? 1);
  if (body.dry_run === true) return json({ ok: true, dry_run: true, version: LEXIN_PARTITION_VERSION,
    checks: cases.map((c: any) => ({ id: c.id, source_error: null, prompt_chars: partitionPrompt(c).length })) });
  const results: any[] = [], calls: any[] = [];
  for (const c of cases) {
    const usage = newAiUsageScope(); let raw: unknown = null, error: string | null = null, out: Awaited<ReturnType<typeof judgeLexinPartition>> | null = null;
    try { out = await withAiUsage(usage, () => judgeLexinPartition(c, (a) => { raw = a; })); }
    catch (e) { error = e instanceof Error ? e.message.slice(0, 300) : String(e).slice(0, 300); }
    calls.push({ repeat, cases: [c.id], usage: usage.rows, error, raw });
    results.push({ id: c.id, repeat, order: c.input.order ?? 'lexin', outcome: error ? 'call_failed' : out?.answer ? 'answer' : 'no_answer',
      protocol: out?.protocol ?? null, answer: out?.answer ?? null, reason: out?.reason ?? null });
  }
  return json({ ok: true, variant: 'lexin-partition', version: LEXIN_PARTITION_VERSION, results, calls });
}
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), {
  status, headers: { 'Content-Type': 'application/json; charset=utf-8' } });

// a fixed order per repeat (seeded), so a rerun gives the same order and the order differs between repeats
function shuffled<T>(list: T[], seed: number): T[] {
  const out = [...list];
  let s = (seed * 2654435761) >>> 0;
  for (let i = out.length - 1; i > 0; i--) {
    s = (Math.imul(s, 1664525) + 1013904223) >>> 0;
    const j = s % (i + 1);
    [out[i], out[j]] = [out[j], out[i]];
  }
  return out;
}

// C-1216-06: edits: [{ find, replace }] - another wording of a rule for this call only; find must occur exactly once
type Edit = { find: string; replace: string };
export const applyEdits = (prompt: string, edits: Edit[]): string => edits.reduce((p, e) => {
  if (p.split(e.find).length !== 2) throw new Error(`EDIT_NOT_UNIQUE: ${e.find.slice(0, 60)}`);
  return p.split(e.find).join(e.replace);
}, prompt);

// C-1217-14: at most two high reviews for the whole project, the experiment included; these three functions and no others
const LEASE_RPC = /^d10_ai_lease_(acquire|keep|release)_v1$/;
async function leaseRpc(name: string, args: Record<string, unknown>): Promise<{ data: any; error: any }> {
  const url = Deno.env.get('SUPABASE_URL'), key = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!LEASE_RPC.test(name) || !url || !key) return { data: null, error: { message: 'LEASE_RPC_UNAVAILABLE' } };
  const r = await fetch(`${url}/rest/v1/rpc/${name}`, { method: 'POST', signal: AbortSignal.timeout(10000), body: JSON.stringify(args),
    headers: { 'Content-Type': 'application/json', apikey: key, Authorization: `Bearer ${key}` } });
  return r.ok ? { data: await r.json(), error: null } : { data: null, error: { message: `HTTP ${r.status}` } };
}
serve((req) => withAiLeases(leaseStore(leaseRpc), () => handle(req)));
async function handle(req: Request): Promise<Response> {
  if (req.method !== 'POST') return json({ ok: false, error: 'Use POST' }, 405);
  // the project's internal authorization (as naob-forms-worker): a secret key (sb_secret_) in apikey, or the legacy service key
  if (!hasInternalSecretApiKey(req.headers.get('apikey'), Deno.env.get('SUPABASE_SECRET_KEYS')) &&
      !hasInternalServiceAuthorization(req.headers.get('authorization'), Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '')) {
    return json({ ok: false, error: 'FORBIDDEN' }, 403);
  }
  const body = await req.json().catch(() => null);
  if (body?.variant === 'lexin-sense') return await runLexin(body);
  if (body?.variant === 'lexin-partition') return await runPartition(body);   // C-1218-31
  const variant = VARIANTS[String(body?.variant ?? '')];
  const cases = Array.isArray(body?.cases) ? body.cases : null;
  const repeats = Number(body?.repeats ?? 1);
  const batchSize = Number(body?.batch_size ?? 3);
  const firstRepeat = Number(body?.first_repeat ?? 1); // lets one run be split into several calls (the time limit of a call)
  const words = Object.hasOwn(WORD_VARIANTS, String(body?.variant ?? ''));
  if (!variant && !words && body?.dry_run !== true) return json({ ok: false, error: 'UNKNOWN_VARIANT', allowed: [...Object.keys(VARIANTS), ...Object.keys(WORD_VARIANTS)] }, 400);
  if (!cases || cases.length < 1 || cases.length > 30 || !Number.isInteger(repeats) || repeats < 1 || repeats > 3 ||
      !Number.isInteger(batchSize) || batchSize < 1 || batchSize > 5 || !Number.isInteger(firstRepeat) || firstRepeat < 1 || firstRepeat > 3) return json({ ok: false, error: 'INVALID_REQUEST' }, 400);
  const edits: Edit[] = Array.isArray(body?.edits) ? body.edits : [];
  if (edits.length > 5 || edits.some((e) => typeof e?.find !== 'string' || !e.find || typeof e?.replace !== 'string' || e.replace.length > 6000)) return json({ ok: false, error: 'INVALID_EDITS' }, 400);
  for (const c of cases) {
    const i = c?.input;
    if (typeof c?.id !== 'string' || typeof i?.lemma !== 'string' || typeof i?.context !== 'string' || !Array.isArray(i?.missing) ||
        typeof i?.answer !== 'object' || i.answer === null) return json({ ok: false, error: 'INVALID_CASE', id: c?.id ?? null }, 400);
    try { JSON.parse(i.context); } catch { return json({ ok: false, error: 'INVALID_CONTEXT', id: c.id }, 400); }
  }
  // only: run just these case ids (one request per model call keeps a request under the gateway limit of 150 s)
  const only = Array.isArray(body?.only) ? new Set(body.only.map(String)) : null;
  const selected = only ? cases.filter((c: any) => only.has(c.id)) : cases;
  if (!selected.length) return json({ ok: false, error: 'NO_CASES_SELECTED' }, 400);
  if (body.dry_run === true) {
    return json({ ok: true, dry_run: true, checks: cases.map((c: any) => ({ id: c.id,
      source_error: sourceSenseError({ ref: 0, lemma: c.input.lemma, pos: c.input.pos ?? 'expression', context: c.input.context,
        missing: c.input.missing, answer: c.input.answer }) })) });
  }
  if (words) return edits.length || repeats !== 1 ? json({ ok: false, error: 'WORDS_ONE_REPEAT_NO_EDITS' }, 400) : await runWords(String(body.variant), selected, batchSize, firstRepeat);
  const results: any[] = [];
  const calls: any[] = [];
  for (let r = 0; r < repeats; r++) {
    const order = shuffled(selected, firstRepeat + r);
    for (let at = 0; at < order.length; at += batchSize) {
      const batch = order.slice(at, at + batchSize);
      const inputs = batch.map((c: any, ref: number) => ({ ref, lemma: c.input.lemma, pos: c.input.pos ?? 'expression',
        context: c.input.context, missing: c.input.missing, answer: c.input.answer }));
      const evidence = new Map<number, any>();
      const usage: any[] = [];
      let decisions = new Map<number, string | null>();
      let error: string | null = null;
      try {
        decisions = await reviewExpressions(inputs, (ref, e) => evidence.set(ref, e), (ref, e) => evidence.set(ref, e),
          { ...variant, onUsage: (u) => usage.push(u), ...(edits.length ? { editPrompt: (p: string) => applyEdits(p, edits) } : {}) });
      } catch (e) { error = e instanceof Error ? e.message.slice(0, 300) : String(e).slice(0, 300); }
      calls.push({ repeat: firstRepeat + r, cases: batch.map((c: any) => c.id), usage, error });
      batch.forEach((c: any, ref: number) => {
        const e = evidence.get(ref);
        results.push({ id: c.id, group: c.group ?? null, repeat: firstRepeat + r, decision: error ? `CALL_FAILED: ${error}` : decisions.get(ref) ?? null,
          reason: e?.reason ?? null, expected: e?.checks?.expected_equivalents ?? null, refusal_kind: e?.checks?.refusal_kind ?? null, added_content: e?.checks?.added_content ?? null, retold_only: e?.checks?.translation_quality?.retold_only === true, checks: e?.checks ? {
            meaning_uk: e.checks.meaning_uk, meaning_en: e.checks.meaning_en, natural_uk: e.checks.natural_uk,
            uk_scope_supported: e.checks.uk_scope_supported, uk_well_formed: e.checks.uk_well_formed,
            en_scope_supported: e.checks.en_scope_supported, same_selected_sense: e.checks.same_selected_sense,
            translation_pairs: e.checks.translation_pairs ?? null, dropped: e.checks.translation_pairs_result?.dropped ?? null,
            translation_reason: e.checks.translation_reason ?? null } : null });
      });
    }
  }
  return json({ ok: true, variant: body.variant, repeats, batch_size: batchSize, results, calls });
}
