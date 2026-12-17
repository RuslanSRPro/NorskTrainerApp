// C-1207-06 (decided 07.12.2026, quality v4): one verdict per translation pair (A) and the Norwegian highlight
// geometry decided by code where it can be proven (D). The reviewer answers are substituted; the real review functions
// (reviewExpressions, reviewGenerated), the write helpers and the evidence binding run.
//   node --experimental-transform-types --test supabase/functions/tests/c1207-06-review-pairs.test.mts
import { leased } from './helpers/ai-leases.mts';   // C-1217-14
import test from 'node:test';
import assert from 'node:assert/strict';
import { reviewExpressions } from '../ai-enrichment-worker/expression-ai.ts';
import { reviewGenerated, sourceSenseError } from '../ai-enrichment-worker/pos-sense-guard.ts';
import { expressionContext, expressionTranslationsPayload } from '../ai-enrichment-worker/expression-quality.ts';
import { acceptedTranslations, translationPairsResult, trimAnswerToPairs } from '../ai-enrichment-worker/translation-review-policy.ts';
import { highlightDecision, targetHighlightCheck } from '../ai-enrichment-worker/example-target.ts';

const quality = { uk_scope_supported: true, en_scope_supported: true, uk_well_formed: true, same_selected_sense: true, quality_reason: '' };
const pair = (index: number, sense_ref: string, over: Record<string, unknown> = {}) => ({ index, sense_ref, uk_supported: true,
  uk_well_formed: true, en_supported: true, same_sense: true, reason: '', ...over });

async function withResponse(verdict: any, run: () => Promise<void>) {
  const fetch = globalThis.fetch;
  const deno = (globalThis as any).Deno;
  (globalThis as any).Deno = { env: { get: () => 'test-key' } };
  globalThis.fetch = (async (_url: unknown, init: any) => {
    const body = JSON.parse(String(init?.body));
    const response = body.contents
      ? { candidates: [{ finishReason: 'STOP', content: { parts: [{ text: JSON.stringify([verdict]) }] } }] }
      : { status: 'completed', output: [{ content: [{ type: 'output_text', text: JSON.stringify({ items: [verdict] }) }] }] };
    return new Response(JSON.stringify(response));
  }) as typeof fetch;
  try { await run(); } finally { globalThis.fetch = fetch; (globalThis as any).Deno = deno; }
}

// An expression with two own senses (the Lexin fixture of expression-g2): ha godt av has the same shape
const idiom = (gloss: string, position: number) => ({ source: 'Lexin', kind: 'idiom', entry_id: '5356', sense_id: null,
  lemma: 'ta vare på', definition: gloss, examples: [], address: { parent_entry_id: '5356', idiom_text: 'ta vare på', gloss, position } });
const context = expressionContext({ id: 'ex-1', lemma: 'ta vare på', pos: 'expression', raw_sources: {},
  verification_evidence: { Lexin: { status: 'done', found: true, usage_match: true,
    evidence: { senses: [idiom('ta hånd om, passe', 89), idiom('beholde, ikke kaste', 120)] } } } });
const c = JSON.parse(context);
const refs = [c.senses[0].ref, c.senses[1].ref];
const answer = { lemma: 'ta vare på', translation_ua: ['піклуватися про', 'піклуватися'], translation_en: ['take care of', 'look after'],
  sense_refs: refs };
const missing = ['translation_ua', 'translation_en'];
const input = { ref: 0, lemma: 'ta vare på', pos: 'expression', context, missing, answer };
const verdict = (pairs: unknown, over: Record<string, unknown> = {}) => ({ ref: 0, lemma: 'ta vare på', meaning_uk: true, meaning_en: true,
  natural_uk: true, example_sense: true, example_translation: true, target_realized: true, form_supported: true, highlights: true,
  highlights_nb: true, highlights_uk: true, reason: '', translation_reason: '', example_reason: '', ...quality,
  translation_pairs: pairs, ...over });

test('fixture: two translations with two named senses pass the code sense checks', () => {
  assert.equal(sourceSenseError(input), null);
});

test('A: second pair repeats the first sense -> dropped with its reason, the first pair is kept and only it is written', async () => {
  let accepted: any = null;
  await withResponse(verdict([pair(0, refs[0]), pair(1, refs[1], { uk_supported: false, en_supported: false,
    reason: 'repeats the first sense instead of keeping' })]), async () => {
    const d = await leased(reviewExpressions)([input], (_r, e) => { accepted = e; });
    assert.equal(d.get(0), null);
  });
  assert.equal(accepted.status, 'accepted');
  assert.deepEqual(accepted.approved_proposal.answer.translation_ua, ['піклуватися про']);
  assert.deepEqual(accepted.approved_proposal.answer.sense_refs, [refs[0]]);
  assert.equal(accepted.dropped_translations.length, 1);
  assert.equal(accepted.dropped_translations[0].translation_ua, 'піклуватися');
  assert.deepEqual(accepted.dropped_translations[0].failed, ['uk_supported', 'en_supported']);
  assert.match(accepted.dropped_translations[0].reason, /repeats the first sense/);
  // the write uses the accepted pair only; writing the dropped one is refused by the evidence binding
  const ai = acceptedTranslations({ ...answer }, accepted);
  const rows = expressionTranslationsPayload(context, accepted, 'ex-1', ai);
  assert.deepEqual(rows.map((r) => r.translation), ['піклуватися про', 'take care of']);
  assert.throws(() => expressionTranslationsPayload(context, accepted, 'ex-1', answer), /AI_EXPRESSION_TRANSLATION_NOT_REVIEWED/);
});

test('A: the overall flags blame the second pair only -> accepted with the first pair (failure attributed to its pair)', async () => {
  let accepted: any = null;
  await withResponse(verdict([pair(0, refs[0]), pair(1, refs[1], { uk_well_formed: false, reason: 'calque' })],
    { meaning_uk: false, natural_uk: false, uk_well_formed: false, translation_reason: 'second Ukrainian equivalent is a calque' }), async () => {
    const d = await leased(reviewExpressions)([input], (_r, e) => { accepted = e; });
    assert.equal(d.get(0), null);
  });
  assert.deepEqual(accepted.approved_proposal.answer.translation_ua, ['піклуватися про']);
});

test('A: the first pair failed -> the translation is refused, with the pair named', async () => {
  let rejected: any = null;
  await withResponse(verdict([pair(0, refs[0], { uk_well_formed: false, reason: 'not idiomatic' }), pair(1, refs[1])]), async () => {
    const d = await leased(reviewExpressions)([input], undefined, (_r, e) => { rejected = e; });
    assert.equal(d.get(0), 'AI_POS_SENSE_REVIEW_REJECTED');
  });
  assert.match(rejected.reason, /TRANSLATION_PAIR_REJECTED: pair 1 uk_well_formed — not idiomatic/);
});

test('A: overall flags positive but no pair list / a wrong sense / a missing pair -> refused (fail closed)', async () => {
  for (const [pairs, code] of [[undefined, /TRANSLATION_PAIRS_MISSING/], [[pair(0, refs[0])], /TRANSLATION_PAIRS_COUNT/],
      [[pair(0, refs[1]), pair(1, refs[0])], /TRANSLATION_PAIRS_SENSE_MISMATCH/], [[pair(0, refs[0]), pair(0, refs[0])], /TRANSLATION_PAIRS_INDEX/]] as const) {
    let rejected: any = null;
    await withResponse(verdict(pairs), async () => {
      const d = await leased(reviewExpressions)([input], undefined, (_r, e) => { rejected = e; });
      assert.equal(d.get(0), 'AI_REVIEW_PROTOCOL_ERROR');   // C-1217-08: not accepted as before, but no verdict about the translation
    });
    assert.match(rejected.reason, code);
  }
});

test('A: overall flag negative while every pair passes -> still refused (an unattributed failure is not dropped)', async () => {
  await withResponse(verdict([pair(0, refs[0]), pair(1, refs[1])], { meaning_uk: false, translation_reason: 'wrong scope' }), async () => {
    const d = await leased(reviewExpressions)([input]);
    assert.equal(d.get(0), 'AI_POS_SENSE_REVIEW_REJECTED');
  });
});

// lyse, noun: two senses of one Ordbøkene article (the second-translation fixture) - the word reviewer, Gemini path
const lyse = JSON.stringify({ dictionary: 'bm', article_id: '36320', lemma: 'lyse', pos: 'noun',
  definitions: ['tran brukt som lampeolje', 'liten fakkel'], examples: [], translation_constraints: [],
  senses: [{ sense_id: '36320:2', sense_no: '1', definition: 'tran brukt som lampeolje', examples: [] },
           { sense_id: '36320:4', sense_no: '2', definition: 'liten fakkel', examples: [] }] });
const word = { ref: 0, lemma: 'lyse', pos: 'noun', context: lyse, missing,
  answer: { lemma: 'lyse', translation_ua: ['ворвань', 'олія'], translation_en: ['train oil', 'oil'], sense_refs: ['36320:2', '36320:4'] } };
const wordVerdict = (pairs: unknown) => ({ ref: 0, lemma: 'lyse', pos: 'noun', translation_supported: true, example_supported: true,
  target_realized: true, form_supported: true, highlights_supported: true, highlights_nb: true, highlights_uk: true,
  language_pair_supported: true, supported: true, reason: '', ...quality, translation_pairs: pairs });

test('A, words: a second translation that is not the second sense is dropped; the first stays', async () => {
  assert.equal(sourceSenseError(word), null);
  let accepted: any = null;
  await withResponse(wordVerdict([pair(0, '36320:2'), pair(1, '36320:4', { uk_supported: false, en_supported: false,
    reason: 'oil is not a small torch' })]), async () => {
    const d = await reviewGenerated([word], (_r, e) => { accepted = e; });
    assert.equal(d.get(0), null);
  });
  assert.deepEqual(accepted.approved_proposal.answer.translation_ua, ['ворвань']);
  assert.equal(accepted.dropped_translations[0].sense_ref, '36320:4');
});

test('A, words: no pair list -> refused', async () => {
  await withResponse(wordVerdict(undefined), async () => {
    const d = await reviewGenerated([word]);
    assert.equal(d.get(0), 'AI_REVIEW_PROTOCOL_ERROR');   // C-1217-08
  });
});

test('A: helpers - no translation requested -> pairs not applicable; trim keeps order and the first sense ref', () => {
  assert.equal(translationPairsResult({ missing: ['example'], answer }, {}).applicable, false);
  const t = trimAnswerToPairs({ ...answer, sense_ref: refs[1] }, [0]);
  assert.deepEqual(t.translation_en, ['take care of']);
  assert.equal(t.sense_ref, refs[0]);
  assert.equal(acceptedTranslations(answer, { status: 'accepted' }), answer);
});

// D: føre tilbake til - the words of the expression are separated by the object: two fragments are right
const fore = JSON.stringify({ basis: 'expression', expression_id: 'ex-2', lemma: 'føre tilbake til', pos: 'expression',
  definitions: ['vise til hva som er årsak'], examples: [], sources: [] });
const foreInput = (nb: string[], uk: string[]) => ({ ref: 0, lemma: 'føre tilbake til', pos: 'expression', context: fore,
  missing: ['example'], answer: { example_nb: 'Vi kan føre forsinkelsen tilbake til tekniske problemer.',
    example_translation_ua: 'Ми можемо пояснити затримку технічними проблемами.', example_highlights_nb: nb, example_highlights_uk: uk } });

test('D: provable geometry - code decides the Norwegian side, the model only the Ukrainian side', () => {
  const right = foreInput(['føre', 'tilbake til'], ['пояснити']);
  assert.equal(targetHighlightCheck(right).status, 'proven_ok');
  // the model wrongly calls «føre» and «tilbake til» adjacent: overridden by the proven positions
  assert.equal(highlightDecision(right, { nb: false, uk: true, all: false }).supported, true);
  // the Ukrainian side stays the model's
  assert.equal(highlightDecision(right, { nb: false, uk: false, all: false }).supported, false);
  // a highlight missing a word of the expression is refused by code whatever the model says
  const partial = foreInput(['føre'], ['пояснити']);
  assert.equal(targetHighlightCheck(partial).status, 'proven_error');
  assert.equal(highlightDecision(partial, { nb: true, uk: true, all: true }).supported, false);
});

test('D: unknown geometry (inflected head without source forms) - the model decides, its parts are kept', () => {
  const ha = { ref: 0, lemma: 'ha godt av', pos: 'expression', missing: ['example'],
    context: JSON.stringify({ basis: 'expression', expression_id: 'ex-3', lemma: 'ha godt av', pos: 'expression', definitions: ['ha nytte av'],
      examples: [], sources: [], example_morphology: { status: 'unavailable', lemma: 'ha', pos: null, reason: 'source_forms_missing' } }),
    answer: { example_nb: 'han kunne hatt godt av å slappe litt av', example_translation_ua: 'йому було б корисно трохи відпочити',
      example_highlights_nb: ['hatt godt av'], example_highlights_uk: ['було б корисно'] } };
  assert.equal(targetHighlightCheck(ha).status, 'unknown');
  const d = highlightDecision(ha, { nb: true, uk: true, all: true });
  assert.equal(d.supported, true);
  assert.deepEqual([d.checks.code, d.checks.model_nb, d.checks.model_uk], ['unknown', true, true]);
  assert.equal(highlightDecision(ha, { nb: false, uk: true, all: false }).supported, false);
  // an older answer without the split verdicts falls back to the joint one
  assert.equal(highlightDecision(ha, { all: true }).supported, true);
});

test('D: the expression review records the split highlight checks in its evidence', async () => {
  let accepted: any = null;
  const ex = foreInput(['føre', 'tilbake til'], ['пояснити']);
  await withResponse({ ref: 0, lemma: 'føre tilbake til', meaning_uk: true, meaning_en: true, natural_uk: true, example_sense: true,
    example_translation: true, target_realized: true, form_supported: true, highlights: false, highlights_nb: false, highlights_uk: true,
    reason: '', translation_reason: '', example_reason: '', ...quality, translation_pairs: [] }, async () => {
    const d = await leased(reviewExpressions)([ex], (_r, e) => { accepted = e; });
    assert.equal(d.get(0), null);
  });
  assert.equal(accepted.highlight_review.status, 'accepted');
  assert.equal(accepted.highlight_checks.code, 'proven_ok');
  assert.equal(accepted.highlight_checks.model_nb, false);
});

// D: forms of the expression component with a confirmed root identity (example-source-context.componentMorphology)
import { componentMorphology } from '../ai-enrichment-worker/example-source-context.ts';
import { exampleTarget } from '../ai-enrichment-worker/example-target.ts';
const formRow = (root: string, lemma: string, pos: string, form_key: string, values: string[]) =>
  ({ expression_id: 'e', root_lexeme_id: root, lemma, pos, article_id: 1, form_key, primary_values: values, alternative_values: [] });
const fore_forms = [formRow('r1', 'føre', 'verb', 'infinitive', ['føre']), formRow('r1', 'føre', 'verb', 'present', ['fører']),
  formRow('r1', 'føre', 'verb', 'preterite', ['førte']), formRow('r1', 'føre', 'verb', 'past_participle', ['ført']),
  formRow('r1', 'føre', 'verb', 'imperative', ['før'])];

test('D forms: the root verb of the expression gives the forms; an inflected example becomes provable', () => {
  const m = componentMorphology('føre tilbake til', fore_forms)!;
  assert.equal(m.status, 'available');
  assert.equal(m.complete, true);
  const ctx = JSON.stringify({ basis: 'expression', expression_id: 'ex-2', lemma: 'føre tilbake til', pos: 'expression',
    definitions: ['vise til hva som er årsak'], examples: [], sources: [], example_morphology: m });
  const ex = (nb: string[]) => ({ ref: 0, lemma: 'føre tilbake til', pos: 'expression', context: ctx, missing: ['example'],
    answer: { example_nb: 'Han førte forsinkelsen tilbake til tekniske problemer.', example_translation_ua: 'Він пояснив затримку технічними проблемами.',
      example_highlights_nb: nb, example_highlights_uk: ['пояснив'] } });
  assert.equal(targetHighlightCheck(ex(['førte', 'tilbake til'])).status, 'proven_ok');
  assert.equal(targetHighlightCheck(ex(['førte'])).status, 'proven_error');
});

test('D forms: no root among the words (ha godt av: root god) or two non-verb roots -> no forms, never a guess', () => {
  assert.equal(componentMorphology('ha godt av', [formRow('g', 'god', 'adjective', 'positive', ['god'])]), null);
  assert.equal(componentMorphology('gå som på egg', [formRow('a', 'egg', 'noun', 'noun_singular_definite', ['egget']),
    formRow('b', 'som', 'noun', 'noun_singular_definite', ['sommen'])]), null);
  const verb = componentMorphology('gå som på egg', [formRow('a', 'egg', 'noun', 'noun_singular_definite', ['egget']),
    formRow('v', 'gå', 'verb', 'preterite', ['gikk'])])!;
  assert.equal(verb.lemma, 'gå');
});

test('D forms: forms of a later word apply to that word only (not to the first word)', () => {
  const m = componentMorphology('gå som på egg', [formRow('a', 'egg', 'noun', 'noun_plural_definite', ['eggene'])])!;
  const ctx = JSON.stringify({ basis: 'expression', expression_id: 'e', lemma: 'gå som på egg', pos: 'expression', definitions: ['x'],
    examples: [], sources: [], example_morphology: m });
  const t = exampleTarget({ lemma: 'gå som på egg', pos: 'expression', context: ctx, missing: ['example'],
    answer: { example_nb: 'De må gå som på eggene.' } });
  assert.equal(t.morphology.status, 'available');
  assert.equal(t.status, 'present');
  const wrong = exampleTarget({ lemma: 'gå som på egg', pos: 'expression', context: ctx, missing: ['example'],
    answer: { example_nb: 'De må eggene som på egg.' } });
  assert.notEqual(wrong.status, 'present');
});
