// C-1201-05: class fixes after job 087f2713 (no network, no paid calls)
// node --test supabase/functions/tests/c1201-05-class-fixes.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
(globalThis as any).Deno ??= { env: { get: () => undefined } };
// the source fetch is captured at import time: a dispatcher is installed before the adapters are imported
let lexinBody = '[]';
globalThis.fetch = (async (req: any) => new Response(String(req?.url ?? req).includes('ukrainsk') ? lexinBody : '[]', { status: 200 })) as typeof fetch;
const { sourceSenseError } = await import('../ai-enrichment-worker/pos-sense-guard.ts');
const { reusedExpression, EXPRESSION_MEANING_AS_WORD } = await import('../ai-enrichment-worker/expression-meaning-guard.ts');
const { ENRICHMENT_REVIEW_PATTERN } = await import('../_shared/d10-review-decisions.ts');
const { checkLexinLive } = await import('../verification/adapters/lexin.ts');

const noArticle = (lemma: string, pos: string, usage: unknown[], definitions: string[] = []) => JSON.stringify({
  lemma, pos, basis: 'no_article', basis_note: 'ordbokene_article_without_explanation', definitions, sources: {},
  examples: [], usage_in_expressions: usage,
});
const input = (lemma: string, pos: string, context: string, answer: any) => ({ ref: 0, lemma, pos, context,
  missing: ['translation_ua', 'translation_en', 'example'], answer });
const friskUsage = [{ expression: 'på ny frisk', explanations: ['på nytt', 'med nye krefter'], examples: ['begynne på ny frisk'] }];

test('frisk noun: the expression sentence as the word example is refused by code', () => {
  const r = sourceSenseError(input('frisk', 'noun', noArticle('frisk', 'noun', friskUsage), {
    translation_ua: ['новий початок'], translation_en: ['new beginning'], example_nb: 'begynne på ny frisk',
    example_translation_ua: 'почати з чистого аркуша', example_highlights_nb: ['begynne på ny frisk'] }));
  assert.equal(r, EXPRESSION_MEANING_AS_WORD);
  assert.ok(ENRICHMENT_REVIEW_PATTERN.test(r!), 'a decision about one card, not a job failure');
});
test('bare verb: lemma + reflexive pronoun is the word\'s own use, not refused', () => {
  const r = sourceSenseError(input('bare', 'verb', noArticle('bare', 'verb', [{ expression: 'bare seg', explanations: [], examples: [] }]), {
    translation_ua: ['утримуватися'], translation_en: ['refrain'], example_nb: 'hun kunne ikke bare seg for å le',
    example_translation_ua: 'вона не могла стриматися від сміху' }));
  assert.notEqual(r, EXPRESSION_MEANING_AS_WORD);
});
test('a card with its own definitions is not touched', () => {
  const ctx = noArticle('frisk', 'noun', friskUsage, ['en tilstand']);
  assert.equal(reusedExpression(JSON.parse(ctx), { example_nb: 'begynne på ny frisk' }, 'frisk'), null);
});
test('an expression card is not touched', () => {
  const ctx = JSON.parse(noArticle('på ny frisk', 'expression', friskUsage));
  assert.equal(reusedExpression(ctx, { example_nb: 'begynne på ny frisk' }, 'på ny frisk'), null);
});
test('the word in its own sentence passes; partial overlap (one word) does not trigger', () => {
  const ctx = JSON.parse(noArticle('frisk', 'noun', friskUsage));
  assert.equal(reusedExpression(ctx, { example_nb: 'Han kjente en frisk i luften' }, 'frisk'), null);
  assert.equal(reusedExpression(ctx, { example_nb: 'ny frisk start' }, 'frisk'), null);
});
test('spelling variants and highlights are checked; punctuation and case ignored', () => {
  const ctx = JSON.parse(noArticle('fram', 'adverb', [{ expression: '[få|ha] fram', explanations: [], examples: [] }]));
  assert.equal(reusedExpression(ctx, { example_nb: 'Vi må HA FRAM papirene.' }, 'fram'), '[få|ha] fram');
  const ctx2 = JSON.parse(noArticle('frisk', 'noun', friskUsage));
  assert.equal(reusedExpression(ctx2, { example_nb: 'x', example_highlights_nb: ['på ny frisk'] }, 'frisk'), 'på ny frisk');
});

const lexinAnswer = JSON.stringify({ result: [
  [{ id: 35453, sub_id: 2, type: 'E-lem', text: 'bare' }, { id: 35453, sub_id: 3, type: 'E-kat', text: 'adverb' },
   { id: 35453, sub_id: 4, type: 'Ukr-kat', text: 'прислівник' }, { id: 35453, sub_id: 5, type: 'E-def', text: 'ikke flere enn' }],
  [{ id: 310, sub_id: 2, type: 'E-lem', text: 'bare' }, { id: 310, sub_id: 3, type: 'E-kat', text: 'subjunksjon' },
   { id: 310, sub_id: 4, type: 'Ukr-kat', text: 'сполучник' }, { id: 310, sub_id: 5, type: 'E-def', text: 'om, hvis' }],
] });
function stubLexin() { lexinBody = lexinAnswer; }
test('Lexin: a Ukrainian category label does not add a part of speech (bare is not a conjunction)', async () => {
  stubLexin();
  const conj: any = await checkLexinLive('bare', 'bare', 'conjunction');
  assert.deepEqual([...conj.pos_scope.found_pos].sort(), ['adverb', 'subjunction']);
  assert.equal(conj.pos_scope.pos_match, 'mismatch');
  stubLexin();
  const subj: any = await checkLexinLive('bare', 'bare', 'subjunction');
  assert.equal(subj.pos_scope.pos_match, 'match');
});
