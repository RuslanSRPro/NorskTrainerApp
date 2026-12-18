// C-1218-06: the review of words with its two reviewers in the experiment: the same prompt, one call, the raw answer, nothing written.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test <this file>
import test from 'node:test';
import assert from 'node:assert/strict';
const env: Record<string, string> = { OPENAI_API_KEY: 'o', GEMINI_API_KEY: 'g', SUPABASE_SECRET_KEYS: '{"a":"sb_secret_test"}', SUPABASE_SERVICE_ROLE_KEY: 's', SUPABASE_URL: 'https://x' };
(globalThis as any).Deno.env.get = (k: string) => env[k];
let sent: { url: string; text: string }[] = [], reply: (url: string) => Response;
(globalThis as any).fetch = async (url: unknown, init: any) => { const b = JSON.parse(init.body); sent.push({ url: String(url), text: b.contents?.[0].parts[0].text ?? b.input }); return reply(String(url)); };
await import('../ai-review-experiment/index.ts'); const serve = (globalThis as any).__served;
const c = (id: string, lemma = 'klok') => ({ id, input: { lemma, pos: 'adjective', missing: ['translation_ua'], context: JSON.stringify({ lemma, pos: 'adjective', article_id: '1', dictionary: 'bm', definitions: ['som har god dømmekraft'] }), answer: { translation_ua: ['розумний'], kept_translation: true } } });
const verdict = (ok: boolean, more: any = {}) => ({ ref: 0, lemma: 'klok', pos: 'adjective', expected_equivalents: 'мудрий', translation_supported: ok, example_supported: true, target_realized: true, form_supported: true, highlights_supported: true, highlights_nb: true, highlights_uk: true,
  language_pair_supported: true, supported: ok, reason: ok ? '' : 'another meaning', uk_scope_supported: ok, en_scope_supported: true, uk_well_formed: true, same_selected_sense: ok, quality_reason: '', added_content: '', refusal_kind: ok ? 'none' : 'other',
  translation_pairs: [{ index: 0, sense_ref: '', uk_supported: ok, uk_well_formed: true, en_supported: true, same_sense: ok, reason: '' }], ...more });
const answer = (v: any[]) => (url: string) => new Response(JSON.stringify(url.includes('openai') ? { status: 'completed', usage: { input_tokens: 10, output_tokens: 5 }, output: [{ content: [{ type: 'output_text', text: JSON.stringify({ items: v }) }] }] }
  : { candidates: [{ finishReason: 'STOP', content: { parts: [{ text: JSON.stringify(v) }] } }], usageMetadata: { promptTokenCount: 10, candidatesTokenCount: 5 } }));
const run = async (body: any) => { sent = []; const r = await serve(new Request('https://x', { method: 'POST', headers: { 'content-type': 'application/json', apikey: 'sb_secret_test' }, body: JSON.stringify(body) })); return { status: r.status, body: await r.json() }; };
test('both reviewers get the same prompt, one call each, without marks of an earlier approval; the raw answer and the tokens come back', async () => {
  reply = answer([verdict(false)]); const seen: string[] = [];
  for (const [variant, host] of [['word-gemini', 'googleapis'], ['word-luna', 'openai']]) {
    const r = await run({ variant, batch_size: 1, cases: [c('W01')] }); assert.equal(r.status, 200, JSON.stringify(r.body)); assert.equal(sent.length, 1); assert.ok(sent[0].url.includes(host));
    assert.deepEqual([r.body.results[0].outcome, r.body.results[0].expected, r.body.results[0].translation_supported], ['refused', 'мудрий', false]);
    assert.ok(r.body.calls[0].raw); assert.deepEqual([r.body.calls[0].usage[0].input_tokens, r.body.calls[0].usage[0].output_tokens], [10, 5]); assert.ok(!/"kept_translation"|W01/.test(sent[0].text.slice(sent[0].text.lastIndexOf('[{')))); seen.push(sent[0].text);
  }
  assert.equal(seen[0], seen[1]);
});
test('accepted, no verdict and a failed call are three different outcomes; nothing is asked twice', async () => {
  for (const [v, want] of [[answer([verdict(true)]), 'accepted'], [answer([]), 'no_verdict'], [() => new Response('busy', { status: 503 }), 'call_failed']] as const) for (const variant of ['word-gemini', 'word-luna']) {
    reply = v as any; const r = await run({ variant, batch_size: 1, cases: [c('W01')] }); assert.equal(r.body.results[0].outcome, want, variant); assert.equal(sent.length, 1); }
});
test('C-1218-14: the same instruction with more reasoning and an exact answer format; the pipeline sends neither', async () => {
  const bodies: any[] = []; const before = (globalThis as any).fetch; (globalThis as any).fetch = async (u: unknown, i: any) => { bodies.push(JSON.parse(i.body)); return before(u, i); };
  reply = answer([verdict(true)]); for (const variant of ['word-luna', 'word-luna-medium']) assert.equal((await run({ variant, batch_size: 1, cases: [c('W01')] })).body.results[0].outcome, 'accepted');
  (globalThis as any).fetch = before; const [low, medium] = bodies, items = (b: any) => b.text.format.schema.properties.items, pairs = (b: any) => items(b).items.properties.translation_pairs;
  assert.equal(low.input, medium.input); assert.deepEqual([low.reasoning, medium.reasoning], [{ effort: 'low' }, { effort: 'medium' }]);
  assert.deepEqual([items(low).minItems, items(medium).minItems, items(medium).maxItems, pairs(low).minItems, pairs(medium).minItems, pairs(medium).maxItems], [undefined, 1, 1, undefined, 1, 1]);
  const { readFileSync } = await import('node:fs'); for (const f of ['word-review.ts', 'index.ts']) assert.ok(!/effort: 'medium'|exact: true/.test(readFileSync(new URL('../ai-enrichment-worker/' + f, import.meta.url), 'utf8')), f);
});
test('C-1218-15: only the exact answer format at the working effort; a short or damaged answer is still no verdict, never an approval', async () => {
  const bodies: any[] = []; const before = (globalThis as any).fetch; (globalThis as any).fetch = async (u: unknown, i: any) => { bodies.push(JSON.parse(i.body)); return before(u, i); };
  reply = answer([verdict(true)]); for (const variant of ['word-luna', 'word-luna-exact']) assert.equal((await run({ variant, batch_size: 1, cases: [c('W01')] })).body.results[0].outcome, 'accepted');
  const [low, exact] = bodies, items = (b: any) => b.text.format.schema.properties.items;
  assert.equal(low.input, exact.input); assert.deepEqual([low.reasoning, exact.reasoning], [{ effort: 'low' }, { effort: 'low' }]);
  assert.deepEqual([items(low).minItems, items(exact).minItems, items(exact).maxItems, items(exact).items.properties.translation_pairs.maxItems], [undefined, 1, 1, 1]);
  for (const bad of [answer([]), answer([verdict(true, { translation_pairs: [] })]), answer([verdict(true, { translation_pairs: [verdict(true).translation_pairs[0], { ...verdict(true).translation_pairs[0], index: 1 }] })]),
    () => new Response(JSON.stringify({ status: 'completed', output: [{ content: [{ type: 'output_text', text: '{"items":[{"ref":0' }] }] }))]) {
    reply = bad as any; const out = (await run({ variant: 'word-luna-exact', batch_size: 1, cases: [c('W01')] })).body.results[0].outcome; assert.ok(['no_verdict', 'call_failed'].includes(out), out);
  }
  (globalThis as any).fetch = before;
});
test('no repeats or edited rules for words; the dry run calls no model', async () => {
  assert.equal((await run({ variant: 'word-luna', repeats: 2, cases: [c('W01')] })).status, 400); assert.equal((await run({ variant: 'word-luna', edits: [{ find: 'a', replace: 'b' }], cases: [c('W01')] })).status, 400);
  const d = await run({ dry_run: true, cases: [c('W01')] }); assert.deepEqual(d.body.checks, [{ id: 'W01', source_error: null }]); assert.equal(sent.length, 0);
});
