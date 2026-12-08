// C-1123-27: empty accepted reason -> fixed reason -> every word gate passes; other gates unchanged.
import test from 'node:test';
import assert from 'node:assert/strict';
//   node --experimental-strip-types --test supabase/functions/tests/c1123-27-review-reason.test.mts
import * as g from '../ai-enrichment-worker/pos-sense-guard.ts';
import { createAiExampleBinding } from '../_shared/example-evidence.ts';
import * as b from '../_shared/ai-review-binding.ts';
(globalThis as any).Deno ??= { env: { get: (k: string) => k === 'GEMINI_API_KEY' ? 'x' : undefined } };
const ctx = JSON.stringify({ dictionary: 'bm', article_id: '12345', lemma: 'forstyrre', pos: 'verb',
  definitions: ['avbryte noen i arbeid eller ro'], examples: [] });
const mock = (reason: string, ok = true) => { (globalThis as any).fetch = async () => ({ ok: true, json: async () => ({ candidates: [{ finishReason: 'STOP',
  content: { parts: [{ text: JSON.stringify([{ ref: 0, lemma: 'forstyrre', pos: 'verb', translation_supported: ok,
    uk_scope_supported:true,en_scope_supported:true,uk_well_formed:true,same_selected_sense:true,quality_reason:'', translation_pairs:[{index:0,sense_ref:'',uk_supported:true,uk_well_formed:true,en_supported:true,same_sense:true,reason:''}] /* C-1207-06: the reviewer's pair verdict */,
    example_supported: true, target_realized: true, form_supported: true, highlights_supported: true, supported: ok, reason }]) }] } }] }) }); };
async function run(reason: string, missing: string[], answer: any, ok = true) {
  mock(reason, ok); let acc: any = null, rej: any = null;
  const d = await g.reviewGenerated([{ ref: 0, lemma: 'forstyrre', pos: 'verb', context: ctx, missing, answer }],
    (_r: number, e: any) => { acc = e; }, (_r: number, e: any) => { rej = e; });
  return { d: d.get(0), acc, rej };
}
const tr = { lemma: 'forstyrre', translation_ua: ['турбувати'], translation_en: ['disturb'] };
const id = { lexemeId: 'id1', languageCode: 'uk' as const, value: 'турбувати' };
test('empty reason: accepted, fixed reason stored, translation gate passes', async () => {
  const { d, acc } = await run('', ['translation_ua', 'translation_en'], tr);
  assert.equal(d, null); assert.equal(acc.reason, g.ACCEPTED_WITHOUT_REASON);
  const ev: any = g.buildEnrichmentEvidence(ctx, acc, id);
  assert.equal(ev.content_binding.value, 'турбувати');
});
test('model reason kept as it is', async () => {
  const { acc } = await run('Fits sense 1.', ['translation_ua', 'translation_en'], tr);
  assert.equal(acc.reason, 'Fits sense 1.');
});
test('whitespace-only reason -> fixed reason', async () => {
  const { acc } = await run('   ', ['translation_ua', 'translation_en'], tr);
  assert.equal(acc.reason, g.ACCEPTED_WITHOUT_REASON);
});
test('rejection unchanged: empty reason does not turn a rejection into acceptance', async () => {
  const { d, acc } = await run('', ['translation_ua', 'translation_en'], tr, false);
  assert.notEqual(d, null); assert.equal(acc, null);
});
test('example gate passes with fixed reason', () => {
  const review = { version: 'd10_ai_pos_sense_v3', status: 'accepted', provider: 'gemini', model: 'm',
    reason: g.ACCEPTED_WITHOUT_REASON, reviewed_at: new Date().toISOString(),
    approved_proposal: { context: JSON.parse(ctx), missing: ['example'], answer: { example_nb: 'Ikke forstyrr meg.', example_translation_ua: 'Не турбуй мене.' } } };
  assert.ok(createAiExampleBinding(ctx, review, { lexemeId: 'id1', exampleNb: 'Ikke forstyrr meg.', translationUk: 'Не турбуй мене.' }));
});
test('gates still refuse, now with the named check', () => {
  const base = { version: 'd10_ai_pos_sense_v3', status: 'accepted', provider: 'gemini', model: 'm', reason: 'r',
    reviewed_at: new Date().toISOString(), approved_proposal: { context: JSON.parse(ctx), missing: ['translation_ua'], answer: { translation_ua: ['турбувати'] } } };
  const t = (rv: any, c = ctx, v = 'турбувати') => { try { b.createTranslationBinding(c, rv, { ...id, value: v }); return 'ok'; } catch (e) { return (e as Error).message; } };
  assert.equal(t(base), 'ok');
  assert.equal(t({ ...base, reason: '' }), 'AI_REVIEWED_CONTENT_MISMATCH: REVIEW_REASON_EMPTY');
  assert.equal(t({ ...base, provider: 'x' }), 'AI_REVIEWED_CONTENT_MISMATCH: REVIEW_PROVIDER');
  assert.equal(t(base, ctx, 'інше'), 'AI_REVIEWED_CONTENT_MISMATCH: VALUE_NOT_IN_REVIEWED_PROPOSAL');
  assert.equal(t(base, JSON.stringify({ ...JSON.parse(ctx), definitions: ['x', 'y'] })), 'AI_REVIEWED_CONTENT_MISMATCH: CONTEXT_CHANGED_AFTER_REVIEW');
  assert.equal(t(undefined), 'AI_REVIEWED_CONTENT_MISMATCH: REVIEW_VERSION');
  assert.equal(t({ ...base, approved_proposal: { ...base.approved_proposal, missing: ['translation_en'] } }), 'AI_REVIEWED_CONTENT_MISMATCH: FIELD_NOT_REVIEWED');
  const noArt = JSON.stringify({ dictionary: null, article_id: null, basis: 'no_article', lemma: 'forstyrre', pos: 'verb', sources: { NAOB: 'x' } });
  const nb = { ...base, approved_proposal: { ...base.approved_proposal, context: JSON.parse(noArt) } };
  assert.equal(t(nb, noArt), 'ok');
  assert.equal(t({ ...nb, reason: '' }, noArt), 'AI_REVIEWED_CONTENT_MISMATCH: PROPOSAL_OR_IDENTITY_MISMATCH: REVIEW_REASON_EMPTY');
  assert.equal(t({ ...nb, approved_proposal: { ...nb.approved_proposal, context: { ...JSON.parse(noArt), sources: {} } } }, JSON.stringify({ ...JSON.parse(noArt), sources: {} })), 'AI_REVIEWED_FALLBACK_BASIS_MISSING');
});
test('read gate (completion contract) accepts what the write gate made with the fixed reason', async () => {
  const { acc } = await run('', ['translation_ua', 'translation_en'], tr);
  const ev: any = g.buildEnrichmentEvidence(ctx, acc, id);
  const r = b.boundAiReviewReason({ entity_id: 'id1', lemma: 'forstyrre', pos: 'verb' },
    { locale: 'uk', value: 'турбувати', original_value: 'турбувати', lexeme_id: 'id1', expression_id: null, provider: 'ai_fallback',
      canonical: true, translation_rank: 1, translation_type: 'primary', source_pos: 'verb', current_article_ids: ['12345'], enrichment_evidence: ev });
  assert.equal(r, null);
});
