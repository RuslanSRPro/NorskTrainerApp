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
test('C-1218-07: the draft rule changes only the example beside a finished card translation, only in its own variant', async () => {
  reply = answer([verdict(true)]); const q = (t: string) => JSON.parse(t.slice(t.lastIndexOf('[{"ref"')))[0];
  const lexin = (uk: string, hl: string[]) => ({ id: 'W01', input: { lemma: 'trykke', pos: 'verb', missing: ['example'], context: JSON.stringify({ lemma: 'trykke', pos: 'verb', article_id: '1', dictionary: 'bm',
    definitions: ['presse'], examples: ['det trykker'], card_translation: { uk: 'тиснути', en: 'press' }, translation_constraints: ['other rule', 'The card shows the translation «тиснути» / «press»: in the Ukrainian sentence render the target by «тиснути» in a form.'] }),
    answer: { example_nb: 'det trykker', example_translation_ua: uk, example_highlights_nb: ['trykker'], example_highlights_uk: hl } } });
  const one = async (variant: string, x: any) => { await run({ variant, batch_size: 1, cases: [x] }); assert.equal(sent.length, 1); return sent[0].text; };
  const other = lexin('Це гнітить.', ['гнітить']), same = lexin('Це тисне.', ['тисне']);
  const now = await one('word-luna', other); assert.equal(q(now).example_wording, undefined); assert.ok(now.includes('render the target by «тиснути»'));
  const draft = await one('word-luna-draft', other); assert.deepEqual(q(draft).example_wording, { card_translation: 'тиснути', word_in_example: ['гнітить'] });
  assert.ok(!draft.includes('render the target by «тиснути»')); assert.ok(draft.includes('need not repeat') && draft.includes('other rule') && draft.includes('EXAMPLE WORDING:'));
  assert.equal(q(await one('word-luna-draft', same)).example_wording, undefined);
  assert.equal(await one('word-luna-draft', c('W01')), await one('word-luna', c('W01')));
});
test('no repeats or edited rules for words; the dry run calls no model', async () => {
  assert.equal((await run({ variant: 'word-luna', repeats: 2, cases: [c('W01')] })).status, 400); assert.equal((await run({ variant: 'word-luna', edits: [{ find: 'a', replace: 'b' }], cases: [c('W01')] })).status, 400);
  const d = await run({ dry_run: true, cases: [c('W01')] }); assert.deepEqual(d.body.checks, [{ id: 'W01', source_error: null }]); assert.equal(sent.length, 0);
});
