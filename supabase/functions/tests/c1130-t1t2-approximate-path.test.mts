// C-1130 T-1 + T-2 (30.11.2026, agreed D1): the approximate path ("≈", a dictionary-confirmed word without its own
// explanation) is worked out honestly - a meaning, an example and its translation in the same meaning, or an honest
// refusal from a closed list - and the sub-articles' own explanations / examples reach the AI as usage of the word
// inside expressions (never as its meaning). Before: only the sub-article NAMES reached the AI (frisk noun, 29.11).
// The live behaviour of the models is NOT proven here (that needs a live run on frisk / bare / a control word).
// node --experimental-transform-types --test supabase/functions/tests/c1130-t1t2-approximate-path.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { articleContext, noArticleContext, refusalOf, senseDiagnosticLine, SUB_ARTICLE_USAGE_RULE, ARTICLE_WITHOUT_EXPLANATION }
  from '../ai-enrichment-worker/pos-sense-guard.ts';
import { APPROXIMATE_PATH_RULE, REFUSAL_CODES } from '../ai-enrichment-worker/main-sense-rules.ts';

const fixture = (name: string) => JSON.parse(readFileSync(new URL(`./fixtures/${name}`, import.meta.url), 'utf8'));
const read = (path: string) => readFileSync(new URL(path, import.meta.url), 'utf8').replace(/\r\n/g, '\n');
// real cached sub-article node (fremst 17885 -> «først og fremst») inside an article without its own explanation
const shape = fixture('ordbokene_shape_sub_article_only_17885.json');

test('T-2: an article without its own explanation keeps its message and carries the sub-article content', () => {
  let error: any = null;
  try { articleContext(shape, '17885', 'fremst', 'adjective', 'bm'); } catch (e) { error = e; }
  assert.ok(error, 'must throw: the article has no own explanation');
  assert.equal(error.message, 'SELECTED_ARTICLE_DEFINITION_MISSING; sub_articles=["først og fremst"]');
  assert.deepEqual(error.subArticleUsage, [{ expression: 'først og fremst', explanations: ['framfor alt', 'særlig'],
    examples: ['de er først og fremst opptatt av kvalitet'] }]);
});

test('T-2: the context gives that content as usage of the word, with the rule that it is not the word\'s meaning', () => {
  const usage = [{ expression: 'først og fremst', explanations: ['framfor alt', 'særlig'], examples: ['de er først og fremst opptatt av kvalitet'] }];
  const c = JSON.parse(noArticleContext('fremst', 'adjective', {}, { allowEmpty: true, step: 'none',
    note: ARTICLE_WITHOUT_EXPLANATION, articleIds: ['17885'], subArticles: ['først og fremst'], subArticleUsage: usage }));
  assert.deepEqual(c.usage_in_expressions, usage);
  assert.deepEqual(c.translation_constraints, [SUB_ARTICLE_USAGE_RULE]);
  assert.match(SUB_ARTICLE_USAGE_RULE, /never a meaning of the word alone/);
  assert.deepEqual(c.definitions, [], 'the expression\'s explanation is never put into the word\'s definitions');
});

test('T-2: names only (no content) -> the context is exactly as before', () => {
  const c = JSON.parse(noArticleContext('frisk', 'noun', {}, { allowEmpty: true, subArticles: ['på ny frisk'] }));
  assert.equal(c.usage_in_expressions, undefined);
  assert.equal(c.translation_constraints.length, 1);
  assert.match(c.translation_constraints[0], /Use their names only to identify the scope/);
});

test('T-1: the refusal is read from a closed list; anything else is recorded as UNLISTED', () => {
  assert.deepEqual([...REFUSAL_CODES], ['NO_OWN_MEANING_FOR_POS', 'ONLY_OTHER_POS_KNOWN', 'MEANING_UNKNOWN', 'NOT_A_FIXED_EXPRESSION']);   // C-1201-07
  assert.deepEqual(refusalOf({ refusal_code: 'NO_OWN_MEANING_FOR_POS', refusal_reason: 'used only in «på ny frisk»' }),
    { code: 'NO_OWN_MEANING_FOR_POS', reason: 'used only in «på ny frisk»' });
  assert.deepEqual(refusalOf({ refusal_code: 'I_DO_NOT_KNOW' }), { code: 'UNLISTED', reason: '' });
  assert.equal(refusalOf({ refusal_code: '' }), null);
  assert.equal(refusalOf({}), null);
});

test('T-1: the problem-list line shows the AI refusal next to the empty-answer code', () => {
  const d = { proposed_sense_refs: [], allowed_refs: [], default_main_sense: null, translations: { uk: [], en: [] },
    translation_counts: { uk: 0, en: 0 }, two_translations_allowed: false,
    refusal: { code: 'NO_OWN_MEANING_FOR_POS', reason: 'used only in «på ny frisk»' } };
  assert.match(senseDiagnosticLine('AI_NO_TRANSLATION_RETURNED', d),
    /^AI_NO_TRANSLATION_RETURNED \(no translation returned: no meaning source was offered, lemma and part of speech only\) \[AI refusal NO_OWN_MEANING_FOR_POS «used only in «på ny frisk»»\]: named/);
});

test('T-1: one rule in both generation models; no instruction to return [] without a refusal', () => {
  const index = read('../ai-enrichment-worker/index.ts');
  const openai = read('../ai-enrichment-worker/openai-json.ts');
  assert.equal(index.split('${APPROXIMATE_PATH_RULE}').length - 1, 2, 'Gemini single + batch prompts');
  assert.ok(openai.includes('${APPROXIMATE_PATH_RULE}'), 'OpenAI retry prompt');
  assert.ok(!index.includes('Return [] only if uncertain.'), 'the old instruction is gone');
  assert.ok(index.includes('with refusal_code ONLY_OTHER_POS_KNOWN'));
  assert.ok(openai.includes('return empty fields with refusal_code and refusal_reason; never guess'));
  assert.match(index, /refusal_code: \{ type: 'STRING', nullable: true \}/);
  assert.match(openai, /refusal_code: str, refusal_reason: str/);
  for (const phrase of ['Work it out honestly', 'all three in the same meaning', 'NO_OWN_MEANING_FOR_POS',
    'not an adjective\'s quality made into a noun', 'never give the meaning of an expression from usage_in_expressions'])
    assert.ok(APPROXIMATE_PATH_RULE.includes(phrase), phrase);
});

test('T-1: the review rejects a meaning made from another part of speech and an expression\'s meaning', () => {
  const guard = read('../ai-enrichment-worker/pos-sense-guard.ts');
  assert.ok(guard.includes('Reject a meaning derived from another part of speech of the\nsame spelling'));
  assert.ok(guard.includes('reject a translation that renders an\nexpression\'s meaning instead of the word\'s own meaning'));
  assert.ok(guard.includes('The example must use the word as this part of speech in the same\nmeaning as the translation'));
});

test('T-2: the worker passes the content from the error to the cascade and into the context', () => {
  const index = read('../ai-enrichment-worker/index.ts');
  assert.ok(index.includes('definitionMissingContext(supabase, candidate, missing, message, (error as any)?.subArticleUsage)'));
  assert.ok(index.includes('naobChoice, articleIds, subArticles, subArticleUsage,'));
});
