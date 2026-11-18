// supabase/functions/main-sense-ai-worker/index.ts
// C-1117-21 (agreed 17.11.2026, package "main sense of the card", part 4): which Lexin entry of a word is its MOST
// COMMON sense. Leases word cards from private.d10_main_sense_ai_queue_v1 (the job's words first), asks the configured
// model (gemini-2.5-flash, no thinking; fallback gpt-6-luna) and records the answers (d10_main_sense_ai_record_v1):
// the AI names ONE entry id of the list; it never writes or changes a translation. The code checks the id.
// Woken by pipeline-supervisor after a job and by pg_cron every 5 minutes.
// Body: { reason?: string, job_id?: string, background?: boolean (default true: answer at once, work in background) }

import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import {
  hasInternalSecretApiKey,
  hasInternalServiceAuthorization,
} from '../_shared/authoritative-morphology-v2/internal-authorization.ts';
import { buildPrompt, parseAnswers, geminiSchema, openaiSchema, type Item, type Answer } from './prompt.ts';

declare const EdgeRuntime: { waitUntil(p: Promise<unknown>): void } | undefined;
const TIME_BUDGET_MS = 110_000;

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json; charset=utf-8' } });
}

async function callGemini(prompt: string, model: string, thinking: string | null): Promise<unknown> {
  const apiKey = Deno.env.get('GEMINI_API_KEY');
  if (!apiKey) throw new Error('GEMINI_API_KEY is not set');
  const generationConfig: Record<string, unknown> = {
    temperature: 0, responseMimeType: 'application/json', responseSchema: geminiSchema(),
  };
  if (thinking !== null && thinking !== '' && !Number.isNaN(Number(thinking))) {
    generationConfig.thinkingConfig = { thinkingBudget: Number(thinking) };
  }
  const res = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', 'x-goog-api-key': apiKey },
    body: JSON.stringify({ contents: [{ role: 'user', parts: [{ text: prompt }] }], generationConfig }),
  });
  if (!res.ok) throw new Error(`Gemini HTTP ${res.status}: ${(await res.text().catch(() => '')).slice(0, 300)}`);
  const data = await res.json();
  return JSON.parse((data?.candidates?.[0]?.content?.parts ?? []).map((p: { text?: string }) => p.text ?? '').join(''));
}

async function callOpenAI(prompt: string, model: string, effort: string | null): Promise<unknown> {
  const apiKey = Deno.env.get('OPENAI_API_KEY');
  if (!apiKey) throw new Error('OPENAI_API_KEY is not set');
  const res = await fetch('https://api.openai.com/v1/chat/completions', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${apiKey}` },
    body: JSON.stringify({
      model,
      messages: [{ role: 'user', content: prompt }],
      response_format: { type: 'json_schema', json_schema: { name: 'answer', strict: true, schema: openaiSchema() } },
      ...(effort ? { reasoning_effort: effort } : {}),
    }),
  });
  if (!res.ok) throw new Error(`OpenAI HTTP ${res.status}: ${(await res.text().catch(() => '')).slice(0, 300)}`);
  const data = await res.json();
  return JSON.parse(String(data?.choices?.[0]?.message?.content ?? '{}'));
}

type Lease = {
  items?: Item[]; model?: string; model_thinking?: string | null; fallback_model?: string;
  fallback_thinking?: string | null; batch_size?: number; batches_per_call?: number;
};

async function ask(model: string, thinking: string | null, items: Item[]): Promise<Answer[]> {
  const raw = model.startsWith('gpt-') ? await callOpenAI(buildPrompt(items), model, thinking)
    : await callGemini(buildPrompt(items), model, thinking);
  return (raw as { items?: Answer[] })?.items ?? [];
}

async function run(jobId: string | null): Promise<Record<string, unknown>> {
  const supabase = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
    { auth: { persistSession: false } });
  const started = Date.now();
  const summary = { batches: 0, items: 0, fallback_used: 0, errors: [] as string[], outcomes: {} as Record<string, number> };
  let maxBatches = 1;
  for (let b = 0; b < maxBatches; b++) {
    if (Date.now() - started > TIME_BUDGET_MS) break;
    const { data, error } = await supabase.rpc('d10_main_sense_ai_lease_v1', { p_limit: 20, p_job_id: jobId });
    if (error) { summary.errors.push(`lease: ${error.message}`); break; }
    const lease = (data ?? {}) as Lease;
    const items = Array.isArray(lease.items) ? lease.items : [];
    maxBatches = Math.max(1, Number(lease.batches_per_call ?? 6));
    if (!items.length) break;
    let model = lease.model ?? 'gemini-2.5-flash';
    let answers: Answer[] = [];
    try {
      answers = await ask(model, lease.model_thinking ?? null, items);
    } catch (primaryError) {
      summary.errors.push(`${model}: ${(primaryError instanceof Error ? primaryError.message : String(primaryError)).slice(0, 200)}`);
      model = lease.fallback_model ?? 'gpt-6-luna';
      try {
        answers = await ask(model, lease.fallback_thinking ?? null, items);
        summary.fallback_used++;
      } catch (fallbackError) {
        summary.errors.push(`${model}: ${(fallbackError instanceof Error ? fallbackError.message : String(fallbackError)).slice(0, 200)}`);
      }
    }
    // every leased item gets a result: an answer with an entry id of ITS list, or an error (retried up to 3 times)
    const results = parseAnswers(items, answers);
    const { data: rec, error: recError } = await supabase.rpc('d10_main_sense_ai_record_v1', { p_results: results, p_model: model });
    if (recError) { summary.errors.push(`record: ${recError.message}`); break; }
    for (const [k, v] of Object.entries((rec?.outcomes ?? {}) as Record<string, number>)) {
      summary.outcomes[k] = (summary.outcomes[k] ?? 0) + Number(v);
    }
    summary.batches++;
    summary.items += items.length;
  }
  console.log('[main-sense-ai-worker]', JSON.stringify({ job_id: jobId, ...summary, ms: Date.now() - started }));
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
  EdgeRuntime.waitUntil(run(jobId).catch((e) => console.error('[main-sense-ai-worker] failed', e)));
  return json({ ok: true, started: true, background: true });
});
