// C-1217-05 / 06 (D116, decided 17.12.2026): the dictionary changed the explanation of the same article.
// node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test <this file>
import { leased } from './helpers/ai-leases.mts';   // C-1217-14
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { basisContinuity, retireReasonOf, wordSenseMoved, G7_DOUBLE_REFUSAL } from '../ai-enrichment-worker/retire-policy.ts';
import { currentExpressionEvidence, expressionEvidence, EXPRESSION_SEMANTIC_REVIEW_VERSION } from '../ai-enrichment-worker/expression-quality.ts';
import { basisReadFromTables } from './helpers/basis-read-from-tables.mts';

let current: ((u: any, init: any) => Promise<Response>) | null = null;
(globalThis as any).fetch = (u: any, init: any) => current ? current(u, init) : Promise.reject(new Error('network call is forbidden in this test'));
(globalThis as any).Deno.env.get = (k: string) => ({ OPENAI_API_KEY: 'k', GEMINI_API_KEY: 'k' } as Record<string, string>)[k];
const W = await import('../ai-enrichment-worker/index.ts');

const ob = (id: string) => ({ provider: 'Ordbokene', dictionary: 'bm', article_id: id });
const one = (id: string, text: string) => ({ basis: 'expression', expression_id: 'e1', lemma: 'foreta seg', pos: 'expression', definitions: [text], examples: [], sources: [ob(id)], translation_constraints: [] });
const many = (id: string, defs: string[]) => ({ ...one(id, ''), definitions: defs, senses: defs.map((definition, i) => ({ ref: `o:${i}`, definition, address: { ...ob(id), position: i + 1 } })) });
const old = (context: any, sense_ref?: string) => ({ ...(sense_ref ? { sense_ref } : {}), review: { reviewed_at: '2026-11-12T20:00:00Z', approved_proposal: { context, answer: {} } } });
const kind = (before: any, today: any, ref?: string) => { const r = basisContinuity(old(before, ref), JSON.stringify(today)); return [r.lost, r.mode, r.evidence.change ?? r.reason]; };

test('each case of the decision', () => {
  const a = one('9', 'ta seg til');
  assert.deepEqual(kind(one('9', 'stille, mange spørsmål; forhøre'), one('9', 'Stille mange spørsmål,  forhøre.')), [false, 'content', null], 'punctuation and lines only');
  assert.deepEqual(kind(a, one('9', 'ta seg til; gjøre')), [false, 'changed', 'supplemented'], 'foreta seg');
  assert.deepEqual(kind(a, one('9', 'noe helt annet')), [false, 'changed', 'rewritten']);
  assert.deepEqual(kind(a, one('9', 'ikke ta seg til')), [false, 'changed', 'rewritten'], 'a part of a longer phrase is not the old explanation');
  assert.deepEqual(kind(one('9', 'x [gammeldags]'), one('9', 'x')), [false, 'changed', 'rewritten'], 'a label is content');
  assert.deepEqual(kind(a, one('8', 'ta seg til; gjøre')), [true, null, 'other_source'], 'another article: the link is lost');
});
test('one article may hold several senses: the number of the article proves no sense', () => {
  // the selected sense is still there, others changed -> its own sense; it is gone -> established again by the review
  assert.deepEqual(kind(many('9', ['a b', 'c d']), many('9', ['a b', 'x y']), 'o:0'), [false, 'content', null]);
  assert.deepEqual(kind(many('9', ['a b', 'c d']), many('9', ['c d', 'x y']), 'o:0'), [false, 'changed', 'rewritten']);
  assert.deepEqual(kind(many('9', ['a b', 'c d']), many('9', ['a b', 'c d'])), [true, null, 'selected_sense_unaddressed'], 'the old sense is unknown');
  const twice = many('9', ['a b', 'a b']);
  assert.deepEqual(kind(one('9', 'a b'), twice), [true, null, 'ambiguous_candidates']);
});

const row = (lang: string, translation: string, context: any, ref?: string) => ({ id: `r-${lang}`, language_code: lang, translation, source: 'ai_fallback',
  translation_type: 'expression_primary', translation_rank: 1, enrichment_evidence: old(context, ref), updated_at: '2026-11-12T20:28:37Z' });
async function g7(before: any, today: any, model: () => Response, ref?: string) {
  const writes: string[] = []; let asked = 0;
  const rows = [row('uk', 'займатися чимось', before, ref), row('en', 'do', before, ref)];
  const from: any = (table: string) => { const b: any = { then: (ok: any) => ok({ data: table === 'entity_translations' ? rows : [], error: null }) };
    for (const m of ['select', 'eq', 'in', 'limit', 'order', 'is', 'or']) b[m] = () => b;
    for (const m of ['insert', 'update', 'upsert', 'delete']) b[m] = () => { writes.push(table); return b; }; return b; };
  const client: any = { from, rpc: async (name: string, args: any) => name === 'd10_basis_read_v1' ? basisReadFromTables(from, args) : { data: null, error: null } };
  current = async () => { asked++; return model(); };
  const c: any = { kind: 'expression', id: 'e1', lemma: 'foreta seg', pos: 'expression', revalidateAi: true, selectedContext: JSON.stringify(today) };
  const errors: any[] = [];
  try { await leased(W.reviewExistingTranslations)(client, [{ candidate: c, missing: ['translation_ua', 'translation_en'], needsReview: [], existingEnglishTranslation: null }] as any,
    [], errors, { store: {} as any, claimToken: 't', deadlineAt: Date.now() + 60000, dryRun: true }); } finally { current = null; }
  return { c, errors, asked, writes };
}
test('the handler: a changed explanation is reviewed; another article is not; an unavailable reviewer changes nothing', async () => {
  const before = one('113947', 'ta seg til');
  const r = await g7(before, one('113947', 'ta seg til; gjøre'), () => new Response('stop', { status: 503 }));
  assert.ok(r.asked > 0, 'the review is asked');
  assert.deepEqual([r.c.basisContinuity?.mode, r.c.basisContinuity?.evidence.change], ['changed', 'supplemented']);
  assert.ok(!r.errors.some((e) => /AI_BASIS_LOST/.test(e.error)));
  assert.deepEqual([r.c.reviewDeferred, r.c.g7Old, r.writes], [true, undefined, []], 'a technical failure: deferred, no refusal, no write');
  const lost = await g7(before, one('1', 'ta seg til; gjøre'), () => new Response('stop', { status: 503 }));
  assert.deepEqual([lost.asked, lost.writes], [0, []]); assert.match(lost.errors[0].error, /^AI_BASIS_LOST: other_source/);
});
test('refused against the changed explanation, and the new one too -> the mark of D108; while the link is lost -> nothing', () => {
  const c = (id: string) => ({ kind: 'expression', selectedContext: JSON.stringify(one(id, 'ta seg til; gjøre')), g7Old: { code: 'AI_POS_SENSE_REVIEW_REJECTED', rows: [{ evidence: old(one('9', 'ta seg til')) }] } });
  assert.equal(retireReasonOf(c('9'), 'AI_POS_SENSE_REVIEW_REJECTED'), G7_DOUBLE_REFUSAL);
  assert.equal(retireReasonOf(c('8'), 'AI_POS_SENSE_REVIEW_REJECTED'), null);
});
test('C-1217-06: an accepted translation stays current when the article was only downloaded again; a changed article makes it old', () => {
  const today = (fetched_at: string, text = 'ta seg til; gjøre', sha = 's1') => JSON.stringify({ ...one('9', text), sources: [{ ...ob('9'), snapshot: { fetched_at, json_sha256: sha } }] });
  const context = today('2026-12-17T08:00:00+00:00');   // what the publication after the accepted review stores: the new explanation
  const review = { status: 'accepted', version: 'd10_ai_pos_sense_v3', policy_version: EXPRESSION_SEMANTIC_REVIEW_VERSION,
    approved_proposal: { context: JSON.parse(context), missing: ['translation_ua'], answer: { translation_ua: ['займатися чимось'] } } };
  const r = { language_code: 'uk', translation: 'займатися чимось', enrichment_evidence: expressionEvidence(context, review, 'e1', { language_code: 'uk', translation: 'займатися чимось' }) };
  assert.equal(currentExpressionEvidence(r, 'e1', context), true);
  assert.equal(currentExpressionEvidence(r, 'e1', today('2026-12-18T08:00:00+00:00')), true);
  assert.equal(currentExpressionEvidence(r, 'e1', today('2026-12-18T08:00:00+00:00', 'noe annet')), false);
  assert.equal(currentExpressionEvidence(r, 'e1', today('2026-12-18T08:00:00+00:00', undefined, 's2')), false);
});

// C-1217-07 (the user's remark on D116): the selected sense is gone, the article keeps several others
const stop = () => new Response('stop', { status: 503 });
test('no address, one explanation then, several today: bound only when its own explanation is the offered sense', async () => {
  const before = one('9', 'ta seg til');
  for (const [name, defs] of [['gone', ['gå bort', 'reise']], ['another, not the main one', ['gå bort', 'ta seg til']]] as [string, string[]][]) {
    const r = await g7(before, many('9', defs), stop);
    assert.equal(r.asked, 0, `${name}: no paid review binds it to the first sense`);
    assert.deepEqual([r.c.g7Old?.code, r.c.g7Old?.rows.length, r.c.reviewDeferred, r.errors, r.writes], ['AI_SENSE_REF_UNKNOWN', 2, undefined, [], []], name);
    assert.match(r.c.g7Old.reason, name === 'gone' ? /^OLD_SENSE_GONE: .*«ta seg til»/ : /^OLD_SENSE_IS_ANOTHER: .*«ta seg til»/);
    // the new translation is refused as well -> the old one stays, marked
    assert.equal(retireReasonOf({ ...r.c, basisFacts: {} }, 'AI_POS_SENSE_REVIEW_REJECTED'), G7_DOUBLE_REFUSAL, name);
  }
  for (const defs of [['ta seg til', 'reise'], ['ta seg til; gjøre', 'reise']]) {
    const r = await g7(before, many('9', defs), stop);
    assert.ok(r.asked > 0 && !r.c.g7Old, `the main sense is its own explanation: ${defs}`);
  }
});
test('an address that is in the article no longer: a new translation, and the old one is marked when it fails', async () => {
  const r = await g7(many('9', ['a b', 'c d']), { ...many('9', ['x y', 'c d']), senses: many('9', ['x y', 'c d']).senses.map((s, i) => ({ ...s, ref: ['o:new', 'o:1'][i] })) }, stop, 'o:0');
  assert.deepEqual([r.asked, r.c.g7Old?.code], [0, 'AI_SENSE_REF_UNKNOWN']);
  assert.match(r.c.g7Old.reason, /^OLD_SENSE_GONE/);
});
test('a word: the numbers of its article moved -> not bound to the other sense; a rewording goes to the review', () => {
  const article = (senses: [string, string][]) => ({ lemma: 'henger', pos: 'noun', definitions: senses.map((s) => s[1]), senses: senses.map(([sense_id, definition]) => ({ sense_id, definition })) });
  const before = old(article([['1:2', 'krok til klær'], ['1:3', 'tilhenger til bil']]), '1:2');
  const now = (senses: [string, string][]) => wordSenseMoved(JSON.stringify(article(senses)), before);
  assert.match(String(now([['1:2', 'tilhenger til bil'], ['1:3', 'krok til klær']])), /^OLD_SENSE_MOVED: .*«krok til klær», today that is sense 1:3, not 1:2$/);
  for (const same of [[['1:2', 'krok til klær'], ['1:3', 'ny']], [['1:2', 'krok eller stativ til klær']], [['1:2', 'Krok til klær.']]] as [string, string][][]) assert.equal(now(same), null);
});
