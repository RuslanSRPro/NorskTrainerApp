// C-1218-08 (D129): gpt-6-luna reviews every word, one card per call side by side; the generator stays Gemini.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test <this file>
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
const env: Record<string, string> = { OPENAI_API_KEY: 'o', GEMINI_API_KEY: 'g' };
(globalThis as any).Deno.env.get = (k: string) => env[k];
let hosts: string[] = [], sizes: number[] = [], open = 0, most = 0, reply: (x: any) => Response | Promise<Response>;
(globalThis as any).fetch = async (url: unknown, init: any) => {
  const b = JSON.parse(init.body), text = b.input ?? b.contents[0].parts[0].text, list = JSON.parse(text.slice(text.lastIndexOf('[{"ref"')));
  hosts.push(new URL(String(url)).host); sizes.push(list.length); most = Math.max(most, ++open); await new Promise((r) => setTimeout(r, 5)); open--; return reply(list[0]);
};
const { reviewWords, WORD_REVIEWER } = await import('../ai-enrichment-worker/word-review.ts');
const { withCallDeadline } = await import('../ai-enrichment-worker/call-deadline.ts');
const input = (ref: number) => ({ ref, lemma: 'klok' + ref, pos: 'adjective', missing: ['translation_ua'], answer: { translation_ua: ['мудрий'] },
  context: JSON.stringify({ lemma: 'klok' + ref, pos: 'adjective', article_id: '1', dictionary: 'bm', definitions: ['som har god dømmekraft'] }) });
const verdict = (x: any, ok: boolean) => new Response(JSON.stringify({ status: 'completed', output: [{ content: [{ type: 'output_text', text: JSON.stringify({ items: [{ ref: x.ref, lemma: x.lemma, pos: x.pos, expected_equivalents: '', added_content: '',
  translation_supported: ok, example_supported: true, target_realized: true, form_supported: true, highlights_supported: true, highlights_nb: true, highlights_uk: true, language_pair_supported: true, supported: ok, reason: ok ? '' : 'another meaning',
  uk_scope_supported: ok, en_scope_supported: true, uk_well_formed: true, same_selected_sense: true, quality_reason: '', refusal_kind: 'none', translation_pairs: [{ index: 0, sense_ref: '', uk_supported: ok, uk_well_formed: true, en_supported: true, same_sense: true, reason: '' }] }] }) }] }] }));
const run = async (n: number, r: typeof reply) => { hosts = []; sizes = []; most = 0; reply = r; const seen: any[] = [], yes: number[] = [], no: number[] = [];
  const d = await reviewWords(Array.from({ length: n }, (_, i) => input(i)) as any, (ref) => yes.push(ref), (ref) => no.push(ref), (ref, dec) => seen.push([ref, dec === null])); return { d, seen, yes, no }; };
test('eight cards: eight calls of one card side by side, only OpenAI; every verdict goes to its own card', async () => {
  const r = await run(8, (x) => verdict(x, x.ref !== 3));
  assert.equal(WORD_REVIEWER, 'openai'); assert.deepEqual([...new Set(hosts)], ['api.openai.com']); assert.deepEqual(sizes, Array(8).fill(1)); assert.equal(most, 8);
  assert.deepEqual([...r.d].filter(([, d]) => d !== null).map(([ref]) => ref), [3]); assert.deepEqual(r.no, [3]); assert.equal(r.yes.length, 7); assert.equal(r.seen.length, 8);
});
test('more cards than lanes: never more than eight at once, none is lost', async () => { const r = await run(19, (x) => verdict(x, true)); assert.equal(most, 8); assert.equal(r.d.size, 19); });
test('one failed call defers its own card; the verdicts of the others stay', async () => {
  const r = await run(3, (x) => x.ref === 1 ? new Response('busy', { status: 503 }) : verdict(x, true));
  assert.deepEqual([r.d.get(0), r.d.get(2)], [null, null]); assert.match(String(r.d.get(1)), /^AI_REVIEW_DEFERRED: error/); assert.deepEqual(r.seen.map((x) => x[0]).sort(), [0, 2]); assert.deepEqual(r.no, []);
});
test('all calls failed: a failed review, not a verdict; too little time left: nothing is paid', async () => {
  await assert.rejects(run(2, () => new Response('busy', { status: 503 })), /WORD_OPENAI_HTTP_503/);
  hosts = []; await assert.rejects(withCallDeadline(Date.now() + 3000, () => reviewWords([input(0)] as any)), /AI_REVIEW_DEFERRED: budget/); assert.equal(hosts.length, 0);
});
test('no caller names a reviewer of its own; the generator is unchanged', () => {
  const read = (f: string) => readFileSync(new URL(f, import.meta.url), 'utf8');
  for (const f of ['../ai-enrichment-worker/index.ts', '../lexin-example-translation-worker/index.ts']) { assert.ok(!/reviewGenerated\(|reviewer: 'gemini'|evidence; \}, 'gemini'/.test(read(f)), f); assert.ok(/reviewWords/.test(read(f)), f); }
  assert.match(read('../ai-enrichment-worker/index.ts'), /else byRef = await callGeminiBatch\(toGenerate\);/);
});
