// C-1217 (17.12.2026): what the control runs of 16.12 showed.
// node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test <this file>
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { basisContinuity } from '../ai-enrichment-worker/retire-policy.ts';
import { openAiJson } from '../ai-enrichment-worker/openai-json.ts';

const src = (id: string, provider = 'Ordbokene') => ({ provider, dictionary: 'bm', article_id: id });
const ctx = (id: string, definitions: string[], extra: Record<string, unknown> = {}) => ({ basis: 'expression', definitions, sources: [src(id)], ...extra });
const approved = (context: unknown) => ({ review: { approved_proposal: { context, answer: { translation_ua: ['x'] } } } });
const lost = (old: unknown, today: unknown) => basisContinuity(approved(old), JSON.stringify(today), {}, null, 1);

test('C-1217-01: the old paragraphs without senses are exactly today\'s explanation: the card is checked again (live: four cards)', () => {
  for (const [id, defs] of [['130712', ['stille mange og grundige spørsmål om noe', 'forhøre']], ['105414', ['fundere på selv', 'overveie, grunne på']],
    ['130708', ['søke informasjon om', 'få greie på', 'forhøre seg']], ['130709', ['brukt forsterkende om noe overraskende og positivt', 'gjett om, du kan tro at']]] as [string, string[]][]) {
    const r = lost(ctx(id, defs), ctx(id, [defs.join('; ')]));
    assert.deepEqual([r.lost, r.mode, r.evidence.checks], [false, 'content', ['all_old_explanations_joined']], id);
  }
});
test('C-1217-01: anything added, removed, reordered, of another article or of two sources stays lost', () => {
  const old = ctx('9', ['a b', 'c d']);
  assert.equal(lost(old, ctx('9', ['a b; c d; e f'])).mode, 'changed');   // C-1217-05: only more was added
  for (const today of ['a b', 'a b; x y']) assert.equal(lost(old, ctx('9', [today])).reason, 'selected_sense_unaddressed', today);
  assert.equal(lost(old, ctx('8', ['a b; c d'])).lost, true);
  assert.equal(lost({ ...old, sources: [src('9'), src('8')] }, ctx('9', ['a b; c d'])).lost, true);
  const naob = { basis: 'expression', sources: [{ provider: 'NAOB', slug: 'x', anchor_id: '5' }] };
  assert.equal(lost({ ...naob, definitions: ['a b', 'c d'] }, { ...naob, definitions: ['a b; c d'] }).lost, true);
});

// the worker itself, against tables in memory
const env: Record<string, string> = { SUPABASE_URL: 'https://test.invalid', SUPABASE_SERVICE_ROLE_KEY: 'k', OPENAI_API_KEY: 'k', GEMINI_API_KEY: 'k' };
let served: any;
(globalThis as any).Deno.env.get = (k: string) => env[k];
(globalThis as any).Deno.serve = (h: any) => { served = h; };
const id = '00000000-0000-4000-8000-000000000001', job = '00000000-0000-4000-8000-000000000002';
const answer = (value: unknown) => new Response(JSON.stringify({ status: 'completed', usage: { input_tokens: 5, output_tokens: 2 },
  output: [{ content: [{ type: 'output_text', text: JSON.stringify(value) }] }] }));
const evidence = { Ordbokene: { status: 'done', evidence: { raw_preview: { article_ids: ['47422'], dictionary_code: 'bm', pos: 'verb' } } } };
const article = { article_id: 47422, lemmas: [{ lemma: 'rangle', paradigm_info: [{ to: null, tags: ['VERB'] }] }], body: { definitions: [{ id: 1, type_: 'definition', elements: [{ id: 2,
  type_: 'definition', elements: [{ type_: 'explanation', content: 'lage skramlende eller ringlende lyd', items: [] }] }] }] } };
async function run(verdict: string | null, basisSource = 'ai_fallback') {
  const calls = { ai: 0, usage: [] as any[] };
  const example = { id: 'e1', lexeme_id: id, language_code: 'nb', source: 'lexin', source_entry_id: 29781, translation_uk: null,
    example_text: 'vi var ute og ranglet om natten', enrichment_evidence: {} };
  const tables: Record<string, any[]> = { lexemes: [{ id, lemma: 'rangle', pos: 'verb', verification_evidence: evidence }], entity_examples: [example] };
  (globalThis as any).__fakeSupabase = {
    from: (t: string) => { const q: any = new Proxy({}, { get: (_o, k) => k === 'then'
      ? (ok: any, no: any) => Promise.resolve({ data: tables[t] ?? [], error: null }).then(ok, no) : () => q }); return q; },
    rpc: async (name: string, args: any) => {
      if (name === 'd10_card_translation_basis_v1') return { data: [{ lexeme_id: id, language_code: 'uk', value: 'дзвеніти', source: basisSource,
        entry_id: basisSource === 'lexin' ? '29781' : null }], error: null };
      if (name === 'd10_lexin_english_binding_get_v1') return { data: verdict && { verdicts: { 29781: { verdict } } }, error: null };
      if (name === 'd10_record_ai_usage_v1') { calls.usage.push(args); return { data: 1, error: null }; }
      return { data: [], error: null };
    },
  };
  (globalThis as any).fetch = async (u: any) => { if (String(u).includes('ord.uib.no')) return new Response(JSON.stringify(article)); calls.ai++; return answer({ items: [] }); };
  const body = await (await served(new Request('https://x', { method: 'POST', headers: { authorization: 'Bearer k' },
    body: JSON.stringify({ lexeme_ids: [id], job_id: job }) }))).json();
  return { body, calls };
}
await import('../lexin-example-translation-worker/index.ts');
test('C-1217-02: a sentence of a Lexin entry proven to be of another sense is not translated; of any other entry it is, as before', async () => {
  const other = await run('other');
  assert.deepEqual([other.body.ok, other.body.candidates, other.calls.ai], [true, 0, 0], JSON.stringify(other.body));
  for (const [verdict, source] of [['same', 'ai_fallback'], ['unproven', 'ai_fallback'], [null, 'ai_fallback'], ['other', 'lexin']] as [string | null, string][]) {
    const r = await run(verdict, source);
    assert.ok(r.body.candidates === 1 && r.calls.ai > 0, `${verdict} ${source}: ${JSON.stringify(r.body)}`);
  }
});
test('C-1217-04: the paid calls of the worker are recorded with the job', async () => {
  const { calls } = await run('same');
  assert.equal(calls.usage.length, 1);
  assert.deepEqual([calls.usage[0].p_job_id, calls.usage[0].p_function, calls.usage[0].p_rows.length], [job, 'lexin-example-translation-worker', calls.ai]);
});
test('C-1217-03: a stress mark leaves the Ukrainian text and its highlight alike; Norwegian accents stay', async () => {
  (globalThis as any).fetch = async () => answer({ uk: 'священика покли\u0301кали', hl: ['покли\u0301кали'], nb: 'e\u0301n idé', i: 'її' });
  assert.deepEqual(await openAiJson('p', {}, 'n'), { uk: 'священика покликали', hl: ['покликали'], nb: 'e\u0301n idé', i: 'її' });
});
