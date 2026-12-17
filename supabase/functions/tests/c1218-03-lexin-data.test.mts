// C-1218-03 (17.12.2026): what the form proves and what is only asked; wide highlights; separators of Lexin; the order inside a sense.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test <this file>
import test from 'node:test';
import assert from 'node:assert/strict';
import { fakeTables, post } from './helpers/fake-tables.mts';
(globalThis as any).Deno.env.get = (k: string) => ({ SUPABASE_URL: 'https://x', SUPABASE_SERVICE_ROLE_KEY: 's', GEMINI_API_KEY: 'k' } as Record<string, string>)[k];
let prompt = '', answer: (items: any[]) => any[] = () => [];
(globalThis as any).fetch = async (_u: unknown, init: any) => { prompt = JSON.parse(init.body).contents[0].parts[0].text; const at = prompt.search(/\[\s*\{\s*"ref": 0/);
  let items: any[] = []; for (let end = prompt.indexOf(']', at); end > 0; end = prompt.indexOf(']', end + 1)) try { items = JSON.parse(prompt.slice(at, end + 1)); break; } catch { /* longer */ }
  return new Response(JSON.stringify({ candidates: [{ content: { parts: [{ text: JSON.stringify(answer(items)) }] } }] })); };
const F = await import('../ai-enrichment-worker/translation-form.ts');
const G: any = await import('../ai-enrichment-worker/pos-sense-guard.ts');
const L = await import('../_shared/lexin-translation-text.ts');
const { fittingFirst } = await import('../_shared/lexin-order.ts');
const N = await import('../ai-enrichment-worker/card-example-need.ts');
const { CONTENT_RULES_VERSION } = await import('../ai-enrichment-worker/translation-review-policy.ts');
await import('../translation-aspect-reorder-worker/index.ts'); const reorder = (globalThis as any).__served;
let use: any; (globalThis as any).__fakeSupabase = { from: (t: string) => use.from(t) };

const declines = [{ form_key: 'positive_plural', value: 'snille' }, { form_key: 'comparative', value: 'snillere' }], not = [{ form_key: 'positive_plural', value: 'snill' }, { form_key: 'comparative', value: 'snillere' }];
const refuses = (p: string, t: string, forms: any = declines) => F.translationPosReason({ translation_ua: [t] }, ['translation_ua'], p, 'snill', forms) !== null;
const asks = (p: string, t: string) => F.posToCheck({ translation_ua: [t] }, ['translation_ua'], p) !== null;
test('a phrase is never refused by its first word: the reviewer is asked', () => {
  for (const t of ['на підпитку', 'поза законом', 'до вподоби', 'слабке світло']) assert.deepEqual([refuses('adjective', t), asks('adjective', t)], [false, true], t);
  for (const t of ['без грошей', 'неохочий', 'великої статури']) assert.deepEqual([refuses('adjective', t), asks('adjective', t)], [false, false], t);
  assert.deepEqual([refuses('verb', 'на взводі'), asks('verb', 'на взводі')], [false, true]);
});
test('translations Lexin itself gives (independent of the audit): right words of an unusual form are not refused', () => {
  for (const t of ['безкоштовно', 'весело', 'добре']) { assert.deepEqual([refuses('adjective', t, not), asks('adjective', t)], [false, true], t); assert.equal(refuses('adjective', t, null), false, 'no forms known - no proof'); }
  for (const t of ['повинен', 'слід', 'можна']) assert.deepEqual([refuses('verb', t), asks('verb', t)], [false, false], t);
  for (const t of ['несхильно', 'погано']) assert.ok(refuses('adjective', t), t); for (const t of ['пилосос', 'виняток']) assert.ok(refuses('verb', t), t);
});
const input = (nb: string, hl: string[], translation = 'проводити') => ({ ref: 0, lemma: 'foreta', pos: 'verb', missing: ['translation_ua', 'example'], answer: { translation_ua: [translation], example_nb: nb, example_highlights_nb: hl, example_highlights_uk: ['проводити'] },
  context: JSON.stringify({ lemma: 'foreta', pos: 'verb', definitions: ['d'], example_morphology: { status: 'available', lemma: 'foreta', pos: 'verb', forms: ['foreta', 'foretar', 'foretok', 'foretatt'].map((value) => ({ form_key: 'f', value })) } }) });
test('a highlight with an object inside is asked about, the word with its auxiliary is not', () => {
  assert.deepEqual(G.wordingOf(input('Vi skal foreta et tankeeksperiment.', ['foreta et tankeeksperiment'])), { highlight_question: ['foreta et tankeeksperiment'] });
  for (const h of ['foreta', 'å foreta', 'har foretatt', 'foreta seg']) assert.deepEqual(G.wordingOf(input('x', [h])), {}, h);
  const all = G.questionNotes([G.wordingOf(input('x', ['foreta et forsøk'], 'на взводі'))]); assert.match(all, /PART OF SPEECH:[\s\S]*WIDE HIGHLIGHT:/); assert.equal(G.questionNotes([{}]), '');
});
test('separators at the edge of a Lexin variant go, everything inside it stays', () => {
  assert.equal(L.cleanTranslationText('розбиватися;|руйнуватися;|вибухати'), 'розбиватися, руйнуватися, вибухати');
  assert.deepEqual(L.cleanTranslationVariants('; припинити;'), ['припинити']); assert.deepEqual(L.cleanTranslationVariants(' ; | , '), []);
  for (const t of ['так би мовити; практично', 'побачити світ (народитися; зʼявитися)', 'що?', 'йти!', 'і т. д.']) assert.equal(L.cleanTranslationText(t), t);
  assert.deepEqual(L.cleanTranslationSenseGroups('будувати; ґрунтуватися'), [['будувати'], ['ґрунтуватися']]);
});
test('only a variant of another meaning moves, behind the others; a doubtful answer moves nothing', () => {
  const v = ['обмінювати', 'замінювати', 'міняти'];
  assert.deepEqual(fittingFirst(v, ['обмінювати']), ['замінювати', 'міняти', 'обмінювати']); assert.deepEqual(fittingFirst(v, ['Міняти ']), v);
  for (const other of [[], null, undefined, v, ['невідоме']]) assert.equal(fittingFirst(v, other), v);
});
const tr = (id: string, translation: string, r: number) => ({ id, lexeme_id: 'L', expression_id: null, language_code: 'uk', translation, translation_type: 'primary', translation_rank: r, source: 'lexin', source_entry_id: 7, sense_rank: 1, aspect_reorder_run: null, aspect_reorder_note: null });
const run = async (tables: any, opts: any = {}) => { const db = fakeTables({ entity_translations: [tr('1', 'розривати', 1), tr('2', 'ламати', 2), tr('3', 'зламати', 3)], lexemes: [{ id: 'L', lemma: 'bryte', pos: 'verb' }], ...tables }, opts); use = db.client;
  const r = await reorder(post({ lexemeIds: ['L'] })); return { r, body: await r.json(), order: [...db.tables.entity_translations].sort((a, b) => a.translation_rank - b.translation_rank).map((x) => x.translation) }; };
const entry = { entity_definitions: [{ lexeme_id: 'L', source_entry_id: 7, source: 'lexin', language_code: 'nb', definition: 'ødelegge' }, { lexeme_id: 'L', source_entry_id: 8, source: 'lexin', language_code: 'nb', definition: 'ANOTHER ENTRY' }],
  entity_examples: [{ id: 'e', lexeme_id: 'L', source_entry_id: 7, source: 'lexin', language_code: 'nb', example_text: 'bryte grener' }] };
test('the order step gets the meaning of its own Lexin entry and puts a variant of another meaning last, also among synonyms', async () => {
  for (const is_synonym_cluster of [true, false]) {
    answer = (items) => items.map((x) => ({ ref: x.ref, ordered_variants: x.variants, other_sense: ['розривати'], is_synonym_cluster, reasoning: 'r' }));
    const x = await run(entry); assert.deepEqual(x.order, ['ламати', 'зламати', 'розривати']); assert.ok(prompt.includes('ødelegge') && prompt.includes('bryte grener') && !prompt.includes('ANOTHER ENTRY'));
    assert.deepEqual((await run({ entity_definitions: [], entity_examples: [] })).order, ['розривати', 'ламати', 'зламати'], 'no explanation - nothing to compare with');
  }
  const f = await run(entry, { failSelect: (t: string) => t === 'entity_definitions' ? 'reset' : null }); assert.equal(f.r.status, 500); assert.deepEqual(f.order, ['розривати', 'ламати', 'зламати']);
});
test('an expression: its own Lexin pair counts after the check; a card without a translation has nothing to compare with', () => {
  const pair = (check?: any) => ({ id: 'p', source: 'lexin', example_text: 'nb', translation_uk: 'uk', enrichment_evidence: check ? { card_sense_check: check } : {} });
  const need = (r: any, basis: string | null, word = false) => { const n = N.exampleNeed([r], [{ id: 'p', sense_class: 'own', translated: true, basis_value: basis, basis_sense_ref: null }], { revalidateAi: true, stale: () => false, translated: () => true, norwegian: () => true, cardIsWord: word }); return [n.usable, n.candidates.length]; };
  assert.deepEqual(need(pair(), 'т'), [false, 1]); assert.deepEqual(need(pair(), null), [true, 0]); assert.deepEqual(need(pair(), 'т', true), [true, 0], 'a word: the Lexin step judges it');
  const ok = { ...N.cardSenseCheck('accepted', { uk: 'т', senseRef: null }, { example_nb: 'nb', translation_uk: 'uk' }), rules: CONTENT_RULES_VERSION };
  assert.deepEqual(need(pair(ok), 'т'), [true, 0]); assert.deepEqual(need(pair(ok), 'інший'), [false, 1]); assert.deepEqual(need(pair({ ...ok, rules: 'old' }), 'т'), [false, 1]);
});
