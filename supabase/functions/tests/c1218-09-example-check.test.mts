// C-1218-09: the example is judged link by link and the code decides; the pipeline is unchanged until the comparison is approved.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test <this file>
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
(globalThis as any).Deno.env.get = (k: string) => ({ OPENAI_API_KEY: 'o', GEMINI_API_KEY: 'g' } as Record<string, string>)[k];
let body: any, verdict: any;
(globalThis as any).fetch = async (_u: unknown, init: any) => { body = JSON.parse(init.body);
  return new Response(JSON.stringify({ status: 'completed', output: [{ content: [{ type: 'output_text', text: JSON.stringify({ items: [verdict] }) }] }] })); };
const { reviewGenerated } = await import('../ai-enrichment-worker/pos-sense-guard.ts');
const { withCardTranslation } = await import('../_shared/lexin-ai-translation-carry.ts');
const context = withCardTranslation(JSON.stringify({ lemma: 'trykke', pos: 'verb', article_id: '1', dictionary: 'bm', definitions: ['presse'], examples: ['det trykker'], translation_constraints: ['another rule'] }), 'тиснути', 'press');
const input = (uk = 'Це тисне.', hl = ['тисне'], more: any = {}) => ({ ref: 0, lemma: 'trykke', pos: 'verb', missing: ['example'], context,
  answer: { example_nb: 'det trykker', example_translation_ua: uk, example_highlights_nb: ['trykker'], example_highlights_uk: hl }, ...more });
const right = { nb_meaning: 'presser', nb_sense: 1, card_senses: [1], same_as_card: true, uk_words: 'тисне', uk_same_meaning: true, uk_natural: true, rest_exact: true, highlight_nb: 'right', highlight_uk: 'right', fault: '' };
const say = (check: any, more: any = {}) => ({ ref: 0, lemma: 'trykke', pos: 'verb', expected_equivalents: '', added_content: '', ...(check ? { example_check: check } : {}), translation_supported: true, example_supported: true, target_realized: true,
  form_supported: true, highlights_supported: true, language_pair_supported: true, supported: true, reason: '', highlights_nb: true, highlights_uk: true, uk_scope_supported: true, en_scope_supported: true, uk_well_formed: true,
  same_selected_sense: true, quality_reason: '', refusal_kind: 'none', translation_pairs: [], ...more });
const run = async (check: any, x: any = input(), links = true, more: any = {}) => { verdict = say(check, more); let yes: any = null, no: any = null;
  const d = await reviewGenerated([x], (_r, e) => { yes = e; }, (_r, e) => { no = e; }, 'openai', undefined, links); return { d: d.get(0), yes, no }; };
test('the meaning of the card is data; the wish to the translator is not shown to the reviewer, the other rules are', async () => {
  const r = await run(right); assert.equal(r.d, null); assert.deepEqual(r.yes.example_check, { ...right, sense_evidence: 'same_number' }); assert.equal(r.yes.highlight_review.status, 'accepted');
  const sent = JSON.parse(body.input.slice(body.input.lastIndexOf('[{"ref"')))[0]; assert.deepEqual(sent.card_meaning, { uk: 'тиснути', en: 'press' });
  assert.ok(!body.input.includes('render the target by')); assert.ok(body.input.includes('another rule') && body.input.includes('EXAMPLE CHECK.'));
  const fields = Object.keys(body.text.format.schema.properties.items.items.properties); assert.ok(fields.indexOf('example_check') < fields.indexOf('translation_supported'));
  assert.deepEqual(r.yes.approved_proposal.context, JSON.parse(context), 'the stored basis is the one of the pipeline');
});
test('one failed link refuses the example although every overall answer says yes', async () => {
  for (const k of ['same_as_card', 'uk_same_meaning', 'uk_natural', 'rest_exact']) { const r = await run({ ...right, [k]: false, fault: 'F' }); assert.equal(r.d, 'AI_POS_SENSE_REVIEW_REJECTED', k); assert.match(r.no.reason, new RegExp(`EXAMPLE_CHECK_FAILED: ${k} - F`)); }
});
test('C-1218-12: the numbers of the explanations are compared by the code, whatever same_as_card says', async () => {
  const c = withCardTranslation(JSON.stringify({ lemma: 'trykke', pos: 'verb', article_id: '1', dictionary: 'bm', definitions: ['presse', 'plage', 'lage bok'], examples: ['det trykker'] }), 'тиснути', 'press'), x = () => input('Це тисне.', ['тисне'], { context: c });
  const r = await run({ ...right, nb_sense: 2, card_senses: [1] }, x()); assert.equal(r.d, 'AI_POS_SENSE_REVIEW_REJECTED'); assert.match(r.no.reason, /same_as_card - the sentence uses explanation 2, the card teaches 1/);
  assert.deepEqual([r.no.example_check.same_as_card, r.no.example_check.same_as_card_said], [false, true], 'the next sentence is taken (C-1218-11)');
  assert.deepEqual(JSON.parse(body.input.slice(body.input.lastIndexOf('[{"ref"')))[0].card_explanations, { 1: 'presse', 2: 'plage', 3: 'lage bok' });
  for (const [n, want] of [[{ nb_sense: 2, card_senses: [1, 2] }, 'same_number'], [{ nb_sense: 0, card_senses: [1] }, 'not_in_article'], [{ nb_sense: 2, card_senses: [] }, 'not_in_article'], [{ nb_sense: 2, card_senses: [1, 2, 3] }, 'all_listed']] as const) {
    const yes = await run({ ...right, ...n }, x()); assert.deepEqual([yes.d, yes.yes.example_check.sense_evidence], [null, want]);
    assert.equal((await run({ ...right, ...n, same_as_card: false, fault: 'F' }, x())).d, 'AI_POS_SENSE_REVIEW_REJECTED', `${want}: the number accepts nothing by itself`);
  }
  for (const n of [{ nb_sense: 9 }, { card_senses: [7] }, { card_senses: [1, 7] }]) assert.equal((await run({ ...right, ...n }, x())).d, 'AI_REVIEW_PROTOCOL_ERROR', JSON.stringify(n));
});
test('the links all pass and the overall answer refuses: not accepted either', async () => { assert.equal((await run(right, input(), true, { example_supported: false, supported: false, reason: 'x' })).d, 'AI_POS_SENSE_REVIEW_REJECTED'); });
test('a missing link is no verdict, not a refusal', async () => {
  for (const c of [null, { ...right, nb_meaning: ' ' }, { ...right, same_as_card: null }, { ...right, highlight_uk: 'not_requested' }, { ...right, nb_sense: null }, { ...right, card_senses: undefined }]) { const r = await run(c); assert.equal(r.d, 'AI_REVIEW_PROTOCOL_ERROR'); assert.equal(r.no.stage, 'review_protocol'); }
});
test('a wrong highlight alone keeps the example and goes to the repair of highlights', async () => {
  for (const c of [{ highlight_nb: 'extra_words' }, { highlight_uk: 'part_missing' }, { highlight_uk: 'wrong_words' }, { uk_words: '' }]) { const r = await run({ ...right, ...c }); assert.equal(r.d, null); assert.equal(r.yes.highlight_review.status, 'pending', JSON.stringify(c)); }
});
test('no separate Ukrainian word: an empty highlight is right; an empty one beside a word is not', async () => {
  assert.equal((await run({ ...right, uk_words: '' }, input('Є.', []))).yes.highlight_review.status, 'accepted'); assert.equal((await run(right, input('Це тисне.', []))).yes.highlight_review.status, 'pending');
});
test('a kept translation beside the example: its meaning is the card, the wish of the pipeline is taken out by what it was built from', async () => {
  const { cardKeepsRule } = await import('../_shared/card-wording.ts');
  const c = JSON.stringify({ lemma: 'trykke', pos: 'verb', article_id: '1', dictionary: 'bm', definitions: ['presse'], translation_constraints: [cardKeepsRule('натискати', 'press')] });
  const x = input('Це тисне.', ['тисне'], { context: c }); (x.answer as any).translation_ua = ['натискати']; (x.answer as any).translation_en = ['press']; (x.answer as any).kept_translation = true;
  await run(right, x); assert.ok(!body.input.includes('render the target by') && !body.input.includes('must render the target')); assert.deepEqual(JSON.parse(body.input.slice(body.input.lastIndexOf('[{"ref"')))[0].card_meaning, { uk: 'натискати', en: 'press' });
});
test('the pipeline does not switch it on; without it nothing of it is sent', async () => {
  const r = await run(null, input(), false); assert.equal(r.d, null); assert.ok(!body.input.includes('EXAMPLE CHECK.') && !body.input.includes('card_meaning') && !JSON.stringify(body.text).includes('example_check'));
  for (const f of ['word-review.ts', 'index.ts']) assert.ok(!/linkCheck|EXAMPLE_CHECK/.test(readFileSync(new URL('../ai-enrichment-worker/' + f, import.meta.url), 'utf8')), f);
});
