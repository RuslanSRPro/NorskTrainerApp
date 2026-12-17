// C-1218-02 (audit C1218_01, 17.12.2026): the part of speech of a translation, another word in the example, highlights of a word
// card, what the prompts say. The lines are real ones of the database; the rules are about classes, no card is named in the code.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test <this file>
import { leased } from './helpers/ai-leases.mts';
import test from 'node:test';
import assert from 'node:assert/strict';
const prompts: string[] = []; let verdict: (refs: any[], openai: boolean) => any[] = () => [];
const list = (p: string) => { for (let at = p.indexOf('[{"ref"'); at >= 0; at = p.indexOf('[{"ref"', at + 1)) try { return JSON.parse(p.slice(at, p.lastIndexOf(']') + 1)); } catch { /* next */ } return []; };
(globalThis as any).Deno.env.get = (k: string) => ({ OPENAI_API_KEY: 'k', GEMINI_API_KEY: 'k' } as Record<string, string>)[k];
globalThis.fetch = (async (u: any, init: any) => { const b = JSON.parse(String(init.body)), openai = String(u).includes('openai'); const p = openai ? String(b.input) : String(b.contents[0].parts[0].text); prompts.push(p);
  const items = verdict(list(p), openai);
  return new Response(JSON.stringify(openai ? { status: 'completed', usage: {}, output: [{ content: [{ type: 'output_text', text: JSON.stringify({ items }) }] }] }
    : { candidates: [{ finishReason: 'STOP', content: { parts: [{ text: JSON.stringify(items) }] } }] })); }) as typeof fetch;
const F: any = await import('../ai-enrichment-worker/translation-form.ts');
const G: any = await import('../ai-enrichment-worker/pos-sense-guard.ts');
const P: any = await import('../ai-enrichment-worker/translation-review-policy.ts');
const { targetHighlightCheck } = await import('../ai-enrichment-worker/example-target.ts');
const { reviewExpressions, generateExpressions } = await import('../ai-enrichment-worker/expression-ai.ts');
const { generateWordsOpenAI } = await import('../ai-enrichment-worker/openai-json.ts');
const W: any = await import('../ai-enrichment-worker/index.ts');

const FORMS = [{ form_key: 'positive_singular_indefinite_common', value: 'x' }, { form_key: 'positive_plural', value: 'xe' }];
const pos = (p: string, t: string, forms: any = FORMS) => F.translationPosReason({ translation_ua: [t] }, ['translation_ua'], p, 'x', forms);
test('a translation of another part of speech is recognised by its form', () => {
  for (const t of ['несхильно', 'погано', 'сухе (про вино)']) assert.match(String(pos('adjective', t)), /is not an adjective/, t);
  for (const t of ['виняток', 'пилосос']) assert.match(String(pos('verb', t)), /is not a verb/, t);
});
test('right translations with an unusual form stay with the reviewer', () => {
  for (const t of ['неохочий', 'синій', 'довгошиїй', 'без грошей', 'великої статури', 'ясний розумом', 'добре вихований', 'схожий на', 'багато', 'інакше', 'рад', 'варт уваги', 'VIP']) assert.equal(pos('adjective', t), null, t);
  for (const t of ['не видавати', 'опановувати', 'дивитися', 'берегти', 'слід', 'бути викликаним', 'щедро платити', 'чекати на', "з'їсти"]) assert.equal(pos('verb', t), null, t);
  for (const t of ['мати', 'дебати', 'варити']) assert.equal(pos('noun', t), null, 'a noun is never judged by its ending: ' + t);
  assert.equal(pos('expression', 'несхильно'), null); assert.equal(F.translationPosReason({ translation_ua: ['несхильно'] }, ['example'], 'adjective'), null, 'only a requested translation');
});
const word = (lemma: string, p: string, answer: any, missing: string[], extra: any = {}) => ({ ref: 0, lemma, pos: p, missing, answer: { lemma, sense_refs: ['1:2'], ...answer },
  context: JSON.stringify({ dictionary: 'bm', provider: 'Ordbokene', lemma, pos: p, article_id: '1', definitions: ['d'], examples: [], senses: [{ sense_id: '1:2', ref: '1:2', definitions: ['d'], examples: [] }], ...extra }) });
test('the wrong part of speech is refused without a payment and the next generation gets the reason in words', async () => {
  prompts.length = 0; let seen: any = null;
  for (const provider of ['gemini', 'openai'] as const) {
    const d = await G.reviewGenerated([word('motvillig', 'adjective', { translation_ua: ['несхильно'] }, ['translation_ua'], { example_morphology: { forms: [{ form_key: 'positive_plural', value: 'motvillige' }] } })], undefined, (_r: number, e: any) => { seen = e; }, provider);
    assert.equal(d.get(0), 'AI_POS_SENSE_REVIEW_REJECTED'); assert.match(seen.reason, /uk_well_formed — «несхильно» is not an adjective in its dictionary form/);
  }
  assert.equal(prompts.length, 0);
});
const wording = (t: string, ...hl: string[]) => F.exampleWording({ example_highlights_uk: hl }, [t]);
test('another word in the example is noticed; a form, an aspect pair, a phrase around the word are the same word', () => {
  for (const [t, h] of [['шурхотіти', 'дзвеніти'], ["горіти яскравим полум'ям", 'палає'], ['керування', 'кермо'], ['у великому обсязі', 'щедро']]) assert.ok(wording(t, h), t);
  for (const [t, ...h] of [['здійснювати', 'здійснити'], ['зупиняти', 'зупинити'], ['цінувати', 'ціную'], ['стримувати себе', 'стрималася'], ['бар (одиниця тиску)', 'бар'], ['вішалка для одягу', 'вішалка'], ['опановувати', 'опанувати'],
    ['брати до уваги', 'брати до уваги'], ['запитувати себе', 'запитав себе'], ['вимкнути', 'вимкнув'], ['називати (кимсь/чимось)', 'назвали', 'Пассопом'], ['дістати', 'дістала'], ['довіра', 'довіряють'], ['посилати за', 'послали за']]) assert.equal(wording(t, ...h), null, t + ' / ' + h);
  assert.equal(F.exampleWording({}, ['слово']), null); assert.equal(wording('', 'слово'), null);
});
const yes = (x: any) => ({ ref: x.ref, lemma: x.lemma, pos: x.pos, translation_supported: true, example_supported: true, supported: true, language_pair_supported: true, target_realized: true, form_supported: true, highlights_supported: true,
  highlights: true, highlights_nb: true, highlights_uk: true, meaning_uk: true, meaning_en: true, natural_uk: true, example_sense: true, example_translation: true, reason: '', translation_reason: '', example_reason: '',
  uk_scope_supported: true, en_scope_supported: true, uk_well_formed: true, same_selected_sense: true, quality_reason: '', refusal_kind: 'none', added_content: '', expected_equivalents: 'палати',
  translation_pairs: [{ index: 0, sense_ref: x.answer?.sense_refs?.[0] ?? '', uk_supported: true, uk_well_formed: true, en_supported: true, same_sense: true, reason: '' }] });
test('the difference is told to the reviewer and refuses nothing by itself; what the reviewer expected is kept for words too', async () => {
  verdict = (r) => r.map(yes);
  const ex = { example_nb: 'Bålet brenner.', example_translation_ua: 'Багаття палає.', example_highlights_nb: ['brenner'], example_highlights_uk: ['палає'] };
  for (const [uk, told] of [['горіти вогнем', true], ['палати', false]] as const) for (const provider of ['gemini', 'openai'] as const) {
    prompts.length = 0; let kept: any = null;
    const d = await G.reviewGenerated([word('brenne', 'verb', { translation_ua: [uk], ...ex }, ['translation_ua', 'example'])], (_r: number, e: any) => { kept = e; }, undefined, provider);
    assert.equal(d.get(0), null); assert.equal(prompts[0].includes('EXAMPLE WORDING:'), told); assert.equal(list(prompts[0])[0].example_wording?.card_translation, told ? uk : undefined);
    assert.equal(kept.review_notes.expected_equivalents, 'палати'); assert.equal(kept.rules, P.CONTENT_RULES_VERSION);
  }
  prompts.length = 0; let kept: any = null;
  const context = JSON.stringify({ basis: 'expression', lemma: 'ta fyr', pos: 'expression', definitions: ['begynne å brenne'], examples: [] });
  const d = await leased(reviewExpressions)([{ ref: 0, lemma: 'ta fyr', pos: 'expression', context, missing: ['translation_ua', 'translation_en', 'example'],
    answer: { translation_ua: ['починати горіти'], translation_en: ['catch fire'], example_nb: 'Huset tok fyr.', example_translation_ua: 'Будинок спалахнув.', example_highlights_nb: ['tok fyr'], example_highlights_uk: ['спалахнув'] } }] as any, (_r, e) => { kept = e; });
  assert.equal(d.get(0), null); assert.ok(prompts[0].includes('EXAMPLE WORDING:')); assert.equal(kept.rules, P.CONTENT_RULES_VERSION);
});
test('every generator and every reviewer gets the same rules; no card of the audit is named in them', async () => {
  verdict = () => [];
  const item = { ref: 0, lemma: 'x', pos: 'verb', missing: ['translation_ua'], max_variants: 1, authoritative_dictionary_context: '{}' };
  const got: Record<string, string> = {};
  for (const [n, run] of [['words gemini', () => W.callGeminiBatch([item])], ['words openai', () => generateWordsOpenAI([item])], ['expressions', () => generateExpressions([item])]] as const) { prompts.length = 0; await run().catch(() => null); got[n] = prompts[0]; }
  for (const [n, p] of Object.entries(got)) for (const r of [P.EXPLANATION_READING_RULE, P.EXAMPLE_SENTENCE_RULE, P.GENERATE_WORDING_RULE]) assert.ok(p.includes(r), n);
  for (const r of [P.EXPLANATION_READING_RULE, P.EXAMPLE_SENTENCE_RULE, P.GENERATE_WORDING_RULE, P.EXAMPLE_WORDING_NOTE]) assert.doesNotMatch(r, /rangle|tiltro|motvillig|gøyal|påfunn|slukke|fyr\b|styring|flamme|foreta|шурх|дзвен|палат|кермо/i);
});
const morph = (lemma: string, p: string, forms: string[]) => ({ example_morphology: { status: 'available', lemma, pos: p, complete: true, forms: forms.map((value) => ({ value, form_key: 'x' })) } });
const hl = (lemma: string, p: string, forms: string[], nb: string, ...fragments: string[]) => targetHighlightCheck(word(lemma, p, { example_nb: nb, example_translation_ua: 'x', example_highlights_nb: fragments, example_highlights_uk: ['x'] }, ['example'], morph(lemma, p, forms)) as any).status;
test('a highlighted fragment without the word of the card is an error; everything the source does not prove stays with the reviewer', () => {
  const F1 = ['foreta', 'foretar', 'foretok', 'foretatt'];
  assert.equal(hl('foreta', 'verb', F1, 'foreta et tankeeksperiment', 'foreta', 'tankeeksperiment'), 'proven_error');
  assert.equal(hl('foreta', 'verb', F1, 'foreta et tankeeksperiment', 'foreta'), 'unknown');
  assert.equal(hl('bok', 'noun', ['bok', 'boken', 'boka'], 'boken (boka) er god', 'boken (boka)'), 'unknown', 'the other gender in parentheses');
  assert.equal(hl('lys', 'adjective', ['lys', 'lyst', 'lyse'], 'de lyse lyse nettene', 'lyse lyse'), 'unknown', 'a repetition');
  assert.equal(targetHighlightCheck(word('foreta', 'verb', { example_nb: 'De foretok noe.', example_highlights_nb: ['noe'], example_highlights_uk: [] }, ['example']) as any).status, 'unknown', 'no forms from the source');
});
