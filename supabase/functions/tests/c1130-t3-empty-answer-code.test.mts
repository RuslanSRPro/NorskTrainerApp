// C-1130 T-3 (30.11.2026): an AI answer without a translation for a requested language gets its own code
// AI_NO_TRANSLATION_RETURNED (was reported as AI_SINGLE_TRANSLATION_REQUIRED = a count problem). Too many translations,
// several meanings in one line and a malformed list keep AI_SINGLE_TRANSLATION_REQUIRED. The new code is a decision
// about one card (never a job failure), is retried once and gets the sense diagnostic.
// node --experimental-transform-types --test supabase/functions/tests/c1130-t3-empty-answer-code.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { sourceSenseError, noTranslationReturned, senseDiagnosticLine, SENSE_DIAGNOSTIC_REASONS, noArticleContext }
  from '../ai-enrichment-worker/pos-sense-guard.ts';
import { ENRICHMENT_REVIEW_CODES, ENRICHMENT_REVIEW_PATTERN } from '../_shared/d10-review-decisions.ts';

// the frisk-noun shape: own article without explanation, no source records -> lemma + part of speech only
const friskContext = noArticleContext('frisk', 'noun', {}, { allowEmpty: true, step: 'none', articleIds: ['18087'], subArticles: ['på ny frisk'] });
const ask = (answer: any, missing = ['translation_ua', 'translation_en']) =>
  sourceSenseError({ ref: 0, lemma: 'frisk', pos: 'noun', context: friskContext, missing, answer });

test('empty forms of an answer are "no translation returned"', () => {
  for (const x of [undefined, null, [], [''], ['  ', '']]) assert.equal(noTranslationReturned(x), true, JSON.stringify(x));
  for (const x of [['свіжість'], ['', 'свіжість'], 'свіжість']) assert.equal(noTranslationReturned(x), false, JSON.stringify(x));
});

test('frisk noun: an empty answer is AI_NO_TRANSLATION_RETURNED, not a count problem', () => {
  assert.equal(ask({ translation_ua: [], translation_en: [] }), 'AI_NO_TRANSLATION_RETURNED');
  assert.equal(ask({}), 'AI_NO_TRANSLATION_RETURNED');
  assert.equal(ask({ translation_ua: [''], translation_en: [''] }), 'AI_NO_TRANSLATION_RETURNED');
  assert.equal(ask({ translation_ua: ['свіжість'], translation_en: [] }), 'AI_NO_TRANSLATION_RETURNED');
});

test('count and format problems keep AI_SINGLE_TRANSLATION_REQUIRED', () => {
  assert.equal(ask({ translation_ua: ['а', 'б', 'в'], translation_en: ['a'] }), 'AI_SINGLE_TRANSLATION_REQUIRED');
  assert.equal(ask({ translation_ua: ['встановити; збудувати'], translation_en: ['set up'] }), 'AI_SINGLE_TRANSLATION_REQUIRED');
  assert.equal(ask({ translation_ua: ['', 'свіжість'], translation_en: ['freshness'] }), 'AI_SINGLE_TRANSLATION_REQUIRED');
  assert.equal(ask({ translation_ua: 'свіжість', translation_en: ['freshness'] }), 'AI_SINGLE_TRANSLATION_REQUIRED');
});

test('the new code is a decision about one card in every shared list (never blocks the job)', () => {
  assert.ok(ENRICHMENT_REVIEW_CODES.includes('AI_NO_TRANSLATION_RETURNED'));
  assert.ok(ENRICHMENT_REVIEW_PATTERN.test('AI_NO_TRANSLATION_RETURNED: translation_ua'));
  assert.ok(SENSE_DIAGNOSTIC_REASONS.has('AI_NO_TRANSLATION_RETURNED'));
  const src = readFileSync(new URL('../ai-enrichment-worker/index.ts', import.meta.url), 'utf8');
  const retry = src.slice(src.indexOf('const REVIEW_RETRY_REASONS'), src.indexOf(']);', src.indexOf('const REVIEW_RETRY_REASONS')));
  assert.ok(retry.includes("'AI_NO_TRANSLATION_RETURNED'"), 'retried once, as before under the old code');
  assert.ok(src.includes('throw new Error(`AI_NO_TRANSLATION_RETURNED: ${field}`)'), 'the writer uses the same rule');
});

test('the problem-list line says whether the AI was offered any meaning', () => {
  const none = { proposed_sense_refs: [], allowed_refs: [], default_main_sense: null, translations: { uk: [], en: [] },
    translation_counts: { uk: 0, en: 0 }, two_translations_allowed: false };
  assert.match(senseDiagnosticLine('AI_NO_TRANSLATION_RETURNED', none), /^AI_NO_TRANSLATION_RETURNED \(no translation returned: no meaning source was offered/);
  assert.match(senseDiagnosticLine('AI_NO_TRANSLATION_RETURNED', { ...none, allowed_refs: ['36320:2'] }),
    /^AI_NO_TRANSLATION_RETURNED \(no translation returned although the basis offers senses\)/);
});
