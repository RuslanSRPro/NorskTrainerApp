// C-1216-02 (R-EN, decided 16.12.2026): a Ukrainian translation confirmed by its own basis is published although the English
// the dictionary keeps on the card belongs to another sense. The English is never taken as proven: the conflict is recorded.
//  - gå over styr (c908cebb): «вийти з-під контролю» passed every check of its own, Lexin «go on the rocks, go to rack and
//    ruin» failed -> the old translation was retired and the new one refused;
//  - stevne, beherske (8c226662): the same for a word (AI_EXISTING_LANGUAGE_SENSE_MISMATCH).
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test supabase/functions/tests/c1216-02-retained-english.test.mts
import { test } from 'node:test';
import assert from 'node:assert/strict';

(globalThis as any).Deno.env.get = (k: string) => ({ OPENAI_API_KEY: 'k', GEMINI_API_KEY: 'k' } as Record<string, string>)[k];
let answer: (input: any) => any = () => ({});
let prompts: string[] = [];
(globalThis as any).fetch = async (url: any, init: any) => {
  const body = JSON.parse(String(init.body)); const prompt = String(body.input); prompts.push(prompt);
  assert.ok(String(url).includes('openai.com'), 'only the OpenAI reviewer is expected');
  const items = answers.map((x) => answer(x));
  return new Response(JSON.stringify({ status: 'completed', usage: {}, output: [{ content: [{ type: 'output_text', text: JSON.stringify({ items }) }] }] }));
};
let answers: any[] = [];
const G = await import('../ai-enrichment-worker/pos-sense-guard.ts');
const E = await import('../ai-enrichment-worker/expression-ai.ts');

const LEXIN = 'go on the rocks, go to rack and ruin';
const styr = (over: Record<string, unknown> = {}) => ({ basis: 'expression', expression_id: 'c361716a-aaea-49d3-af6b-5b0003101dda', lemma: 'gå over styr',
  pos: 'expression', definitions: ['komme ut av kontroll'], examples: ['økonomien gikk over styr'],
  sources: [{ provider: 'Ordbokene', dictionary: 'bm', article_id: '105573' }], translation_constraints: [],
  kept_english_translation: LEXIN, retained_language_basis: { language: 'en', source: 'lexin', entry_id: '31278', sense_ref: null }, ...over });
const stevne = (over: Record<string, unknown> = {}) => ({ article_id: '57086', dictionary: 'bm', lemma: 'stevne', pos: 'verb',
  definitions: ['sette kurs, styre'], examples: [], senses: [{ ref: '57086:2', definition: 'sette kurs, styre' }], translation_constraints: [],
  kept_english_translation: 'summons', retained_language_basis: { language: 'en', source: 'lexin', entry_id: '17491', sense_ref: null }, ...over });
type Case = { word: boolean; context: any; uk: string; en: string; missing?: string[] };
const STYR: Case = { word: false, context: styr(), uk: 'вийти з-під контролю', en: LEXIN };
const STEVNE: Case = { word: true, context: stevne(), uk: 'прямувати', en: 'summons' };
/** the verdict the live reviewer gave (8c226662 / c908cebb): the Ukrainian passes, only the dictionary English fails */
const live = (x: any, over: Record<string, unknown> = {}, pair: Record<string, unknown> = {}) => ({ ref: x.ref, lemma: x.lemma, pos: x.pos,
  translation_supported: true, example_supported: true, supported: false, language_pair_supported: false, target_realized: true, form_supported: true,
  highlights_supported: true, highlights: true, highlights_nb: true, highlights_uk: true, meaning_uk: true, meaning_en: false, natural_uk: true,
  example_sense: true, example_translation: true, reason: 'The English equivalents are narrower than the defined sense.', translation_reason: 'the English adds ruin',
  example_reason: '', uk_scope_supported: true, uk_well_formed: true, en_scope_supported: false, same_selected_sense: false,
  quality_reason: 'the retained English names ruin', ...over,
  translation_pairs: [{ index: 0, sense_ref: x.answer.sense_refs?.[0] ?? '', uk_supported: true, uk_well_formed: true, en_supported: false, same_sense: false, reason: 'English differs', ...pair }] });
async function review(c: Case, verdict: (x: any) => any) {
  const refs = c.context.senses?.length ? { sense_refs: [c.context.senses[0].ref] } : {};
  const input = { ref: 0, lemma: c.context.lemma, pos: c.context.pos, context: JSON.stringify(c.context), missing: c.missing ?? ['translation_ua'],
    answer: { lemma: c.context.lemma, translation_ua: [c.uk], translation_en: [c.en], ...refs } } as any;
  answers = [input]; answer = verdict; prompts = [];
  let accepted: any = null, rejected: any = null;
  const take = (_: number, e: any) => { accepted = e; }, refuse = (_: number, e: any) => { rejected = e; };
  const d = c.word ? await G.reviewGenerated([input], take, refuse, 'openai') : await E.reviewExpressions([input], take, refuse);
  return { decision: d.get(0), accepted, rejected };
}
for (const c of [STYR, STEVNE]) {
  const name = c.context.lemma;
  test(`${name}: the Ukrainian passed its own checks, only the kept dictionary English failed -> accepted, the conflict is named`, async () => {
    const r = await review(c, live);
    assert.equal(r.decision, null, JSON.stringify(r.rejected?.reason));
    const k = r.accepted.retained_language_conflict;
    assert.equal(k.language, 'en'); assert.equal(k.value, c.en); assert.equal(k.source, 'lexin');
    assert.equal(k.entry_id, c.context.retained_language_basis.entry_id); assert.ok(k.reason.length > 0);
    assert.notEqual(r.accepted.language_pair_supported, true, 'the pair is never reported as confirmed');
    assert.notEqual(r.accepted.translation_quality?.pair, true);
  });
  test(`${name}: the English fits -> accepted without a conflict`, async () => {
    const r = await review(c, (x) => live(x, { language_pair_supported: true, same_selected_sense: true, en_scope_supported: true, meaning_en: true, supported: true }, { en_supported: true, same_sense: true }));
    assert.equal(r.decision, null); assert.equal(r.accepted.retained_language_conflict, undefined);
  });
  // a refusal of the Ukrainian itself stays a refusal, whatever the English is
  for (const [what, over, pair] of [
    ['scope', { uk_scope_supported: false }, {}], ['form', { uk_well_formed: false }, {}], ['pair meaning', {}, { uk_supported: false }],
    ['pair form', {}, { uk_well_formed: false }], ['the own check', c.word ? { translation_supported: false } : { meaning_uk: false }, {}],
    ...(c.word ? [] : [['natural', { natural_uk: false }, {}] as const]),
  ] as const) test(`${name}: the Ukrainian itself fails (${what}) -> refused`, async () => {
    const r = await review(c, (x) => live(x, over, pair)); assert.notEqual(r.decision, null); assert.equal(r.accepted, null);
  });
  test(`${name}: an incomplete pair list proves nothing -> refused`, async () => {
    assert.notEqual((await review(c, (x) => ({ ...live(x), translation_pairs: [] }))).decision, null);
  });
  test(`${name}: no explanation of its own -> the dictionary English may be the only evidence, refused`, async () => {
    const context = { ...c.context, definitions: [], senses: [], ...(c.word ? {} : { no_definition: true }) };
    const r = await review({ ...c, context: c.word ? { ...context, definitions: [] } : context }, (x) => live({ ...x, answer: { ...x.answer, sense_refs: [] } }));
    assert.notEqual(r.decision, null);
  });
  test(`${name}: the explanation comes from the SAME Lexin entry as the English -> not another sense, refused`, async () => {
    const entry = c.context.retained_language_basis.entry_id;
    const context = c.word ? stevne({ senses: [{ ref: '57086:2', definition: 'sette kurs, styre', address: { provider: 'Lexin', entry_id: entry } }] })
      : styr({ sources: [{ provider: 'Lexin', entry_id: entry }] });
    assert.notEqual((await review({ ...c, context }, live)).decision, null);
  });
  test(`${name}: the reviewer is told to judge the Ukrainian by its own basis`, async () => {
    await review(c, live); assert.match(prompts[0], /RETAINED DICTIONARY ENGLISH/);
  });
}
test('the English is asked for, the Ukrainian is kept: a conflict still refuses the English', async () => {
  for (const c of [STYR, STEVNE]) {
    const { kept_english_translation: _k, ...rest } = c.context;
    const context = { ...rest, kept_ukrainian_translation: c.uk, retained_language_basis: { language: 'uk', source: 'lexin', entry_id: '1', sense_ref: null } };
    assert.notEqual((await review({ ...c, context, missing: ['translation_en'] }, (x) => live(x, { en_scope_supported: true, meaning_en: true }, { en_supported: true }))).decision, null);
  }
});
test('a pair the AI made itself is no dictionary English: its failed English refuses as before', async () => {
  for (const c of [STYR, STEVNE]) {
    const { kept_english_translation: _k, retained_language_basis: _b, ...context } = c.context;
    assert.notEqual((await review({ ...c, context, missing: ['translation_ua', 'translation_en'] }, live)).decision, null);
  }
});
