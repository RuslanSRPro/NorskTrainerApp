// C-1218-23: the experiment of the Lexin sense check: fixed roles, only the order changes, the code decides what is a verdict.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test <this file>
import test from 'node:test';
import assert from 'node:assert/strict';
const env: Record<string, string> = { OPENAI_API_KEY: 'o', GEMINI_API_KEY: 'g', SUPABASE_SECRET_KEYS: '{"a":"sb_secret_test"}', SUPABASE_SERVICE_ROLE_KEY: 's', SUPABASE_URL: 'https://x' };
(globalThis as any).Deno.env.get = (k: string) => env[k];
let sent: any[] = [], reply: unknown = null;
(globalThis as any).fetch = async (url: unknown, init: any) => { sent.push(JSON.parse(init.body));
  return new Response(JSON.stringify({ status: 'completed', usage: { input_tokens: 10, output_tokens: 5 }, output: [{ content: [{ type: 'output_text', text: JSON.stringify(reply) }] }] })); };
await import('../ai-review-experiment/index.ts'); const serve = (globalThis as any).__served;
const run = async (body: any) => { sent = []; const r = await serve(new Request('https://x', { method: 'POST', headers: { 'content-type': 'application/json', apikey: 'sb_secret_test' }, body: JSON.stringify(body) })); return { status: r.status, body: await r.json() }; };
const lane = (swap = false, extra: any = {}) => ({ id: 'X01', group: 'похоже на видовую пару', reference: 'самостоятельное', input: { lemma: 'låne', pos: 'verb', swap, ...extra, entries: [
  { role: 'current', homograph: null, translations_uk: ['брати в борг', 'позичати'], translations_en: ['borrow'], explanation_uk: 'брати щось на час', examples: ['låne penger av noen'] },
  { role: 'candidate', homograph: null, translations_uk: ['давати в борг', 'позичати'], translations_en: ['lend'], explanation_uk: 'давати щось на час', examples: ['jeg skal låne deg en tier'] }] } });
const v = (more: any = {}) => ({ items: [{ verdict: 'independent', other_binding_kind: 'none', insufficient_reason: 'none', difference: 'direction', reason: 'give versus take', ...more }] });

test('the model sees the dictionary data and the roles only; the swap changes the order, not the roles', async () => {
  reply = v();
  const a = await run({ variant: 'lexin-sense', cases: [lane(false)] }), b = await run({ variant: 'lexin-sense', cases: [lane(true)] });
  assert.equal(a.body.results[0].outcome, 'verdict'); assert.equal(b.body.results[0].swap, true);
  const data = (s: any) => JSON.parse(s.input.slice(s.input.indexOf('DATA:\n') + 6));
  const da = data((await run({ variant: 'lexin-sense', cases: [lane(false)] }), sent[0])), db = data((await run({ variant: 'lexin-sense', cases: [lane(true)] }), sent[0]));
  assert.deepEqual(da.entries.map((e: any) => e.role), ['current', 'candidate']); assert.deepEqual(db.entries.map((e: any) => e.role), ['candidate', 'current']);
  assert.deepEqual(da.entries[1], db.entries[0]);
  assert.ok(!/видовую|самостоятельное|reference|group|X01/.test(sent[0].input), 'no group, reference or id reaches the model');
  assert.deepEqual(sent[0].reasoning, { effort: 'low' }); const it = sent[0].text.format.schema.properties.items;
  assert.deepEqual([it.minItems, it.maxItems, it.items.properties.verdict.enum], [1, 1, ['independent', 'same', 'other_binding', 'insufficient']]);
});
test('the code decides what is a verdict: a value outside the lists or a verdict without its detail is none', async () => {
  for (const [r, want] of [[v({ verdict: 'other_binding', difference: 'none' }), 'other_binding_without_kind'], [v({ verdict: 'insufficient', difference: 'none' }), 'insufficient_without_reason'],
    [v({ difference: 'none' }), 'independent_without_difference'], [v({ verdict: 'maybe' }), 'value_outside_list'], [{ items: [] }, 'verdict_missing']] as const) {
    reply = r; const out = (await run({ variant: 'lexin-sense', cases: [lane()] })).body.results[0]; assert.deepEqual([out.outcome, out.protocol], ['no_verdict', want]);
  }
  reply = v({ verdict: 'insufficient', insufficient_reason: 'mixed_senses', difference: 'none' });
  assert.deepEqual(((x) => [x.outcome, x.verdict, x.insufficient_reason])((await run({ variant: 'lexin-sense', cases: [lane()] })).body.results[0]), ['verdict', 'insufficient', 'mixed_senses']);
});
test('a case needs one current and one candidate entry; the dry run calls no model', async () => {
  const bad = lane(); bad.input.entries[1].role = 'current' as any;
  assert.equal((await run({ variant: 'lexin-sense', cases: [bad] })).body.error, 'ROLES_CURRENT_AND_CANDIDATE');
  const d = await run({ variant: 'lexin-sense', dry_run: true, cases: [lane()] }); assert.equal(sent.length, 0); assert.equal(d.body.version, 'd124_lexin_sense_v1');
  assert.ok(d.body.checks[0].prompt_chars > 1000);
});
test('the pipeline does not use the Lexin sense check', async () => {
  const { readdirSync, readFileSync } = await import('node:fs');
  for (const f of readdirSync(new URL('../ai-enrichment-worker/', import.meta.url)).filter((f: string) => f.endsWith('.ts')))
    assert.ok(!readFileSync(new URL('../ai-enrichment-worker/' + f, import.meta.url), 'utf8').includes('lexin-sense'), f);
});
