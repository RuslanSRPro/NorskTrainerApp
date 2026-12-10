// C-1201-07 (decided 01.12.2026): an expression without whole-unit confirmation gets the approximate path ("≈") with
// honest refusals; a confirmed refusal or a double G7 refusal (old and new both rejected by review) retires the AI content.
// node --experimental-transform-types --import <bound-fetch> --test supabase/functions/tests/c1201-07-expression-approx-g7-retire.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { expressionContext } from '../ai-enrichment-worker/expression-quality.ts';
import { REFUSAL_CODES, UNCONFIRMED_EXPRESSION_RULE } from '../ai-enrichment-worker/main-sense-rules.ts';
import { refusalOf } from '../ai-enrichment-worker/pos-sense-guard.ts';
import { retireReasonOf, G7_DOUBLE_REFUSAL } from '../ai-enrichment-worker/retire-policy.ts';
const read = (p: string) => readFileSync(new URL(p, import.meta.url), 'utf8').replace(/\r\n/g, '\n');
const exprAi = read('../ai-enrichment-worker/expression-ai.ts');
const index = read('../ai-enrichment-worker/index.ts');
const sql = read('../../migrations/20261201210000_d10_c1201_07_expression_approx_and_g7_retire_v1.sql');

// a gloss of ANOTHER expression (parent «gripe») must never reach the unconfirmed one
const row = { id: 'e-1', lemma: 'gripe seg i det', pos: 'expression',
  raw_sources: { source: 'NAOB', source_type: 'uttrykk', glosses: [
    { type: 'direct', naob_form: 'gripe', slug: 'gripe', gloss: 'ta tak i' }] },
  verification_evidence: { NAOB: { status: 'done', whole_unit_match: false } } };

test('unconfirmed expression: no throw, approximate context without any foreign explanation', () => {
  const c = JSON.parse(expressionContext(row));
  assert.equal(c.unconfirmed_unit, true);
  assert.equal(c.no_definition, true);
  assert.deepEqual(c.definitions, []);
  assert.deepEqual(c.sources, []);
  assert.doesNotMatch(JSON.stringify(c), /ta tak i/);
  assert.equal(c.translation_constraints[0], UNCONFIRMED_EXPRESSION_RULE);
});

test('the AI may refuse honestly: NOT_A_FIXED_EXPRESSION and MEANING_UNKNOWN are on the closed list', () => {
  assert.ok((REFUSAL_CODES as readonly string[]).includes('NOT_A_FIXED_EXPRESSION'));
  assert.deepEqual(refusalOf({ refusal_code: 'NOT_A_FIXED_EXPRESSION', refusal_reason: 'free combination' }),
    { code: 'NOT_A_FIXED_EXPRESSION', reason: 'free combination' });
  assert.match(UNCONFIRMED_EXPRESSION_RULE, /NOT_A_FIXED_EXPRESSION/);
  assert.match(UNCONFIRMED_EXPRESSION_RULE, /MEANING_UNKNOWN/);
});

test('expression generation returns the refusal fields; both prompts carry the unconfirmed rule', () => {
  assert.match(exprAi, /refusal_code: string, refusal_reason: string \}\);/);
  assert.match(exprAi, /\$\{noDefinitionNote\(inputs\)\}\$\{unconfirmedGenerationRule\(inputs\)\}/);
  assert.match(exprAi, /\$\{noDefinitionNote\(eligible\)\}\$\{unconfirmedReviewNote\(eligible\)\}/);
});

const diag = (code: string) => ({ sense_diagnostic: { refusal: { code, reason: '' } } });
const g7 = (code: string) => ({ rows: [], reason: 'x', code });

test('confirmed refusals retire: word own-meaning codes, expression NOT_A_FIXED_EXPRESSION', () => {
  assert.equal(retireReasonOf({ kind: 'lexeme', qualityDiagnostic: diag('NO_OWN_MEANING_FOR_POS') }, 'AI_NO_TRANSLATION_RETURNED'), 'NO_OWN_MEANING_FOR_POS');
  assert.equal(retireReasonOf({ kind: 'lexeme', qualityDiagnostic: diag('ONLY_OTHER_POS_KNOWN') }, 'AI_NO_TRANSLATION_RETURNED'), 'ONLY_OTHER_POS_KNOWN');
  assert.equal(retireReasonOf({ kind: 'expression', qualityDiagnostic: diag('NOT_A_FIXED_EXPRESSION') }, 'AI_SINGLE_TRANSLATION_REQUIRED'), 'NOT_A_FIXED_EXPRESSION');
  // cross-kind codes do not count
  assert.equal(retireReasonOf({ kind: 'expression', qualityDiagnostic: diag('NO_OWN_MEANING_FOR_POS') }, 'AI_NO_TRANSLATION_RETURNED'), null);
  assert.equal(retireReasonOf({ kind: 'lexeme', qualityDiagnostic: diag('NOT_A_FIXED_EXPRESSION') }, 'AI_NO_TRANSLATION_RETURNED'), null);
});

test('MEANING_UNKNOWN alone retires nothing; with a double G7 review refusal it does', () => {
  assert.equal(retireReasonOf({ kind: 'expression', qualityDiagnostic: diag('MEANING_UNKNOWN') }, 'AI_SINGLE_TRANSLATION_REQUIRED'), null);
  assert.equal(retireReasonOf({ kind: 'expression', qualityDiagnostic: diag('MEANING_UNKNOWN'), g7Old: g7('AI_POS_SENSE_REVIEW_REJECTED') },
    'AI_SINGLE_TRANSLATION_REQUIRED'), G7_DOUBLE_REFUSAL);
  assert.equal(retireReasonOf({ kind: 'lexeme', g7Old: g7('AI_EXISTING_LANGUAGE_SENSE_MISMATCH') }, 'AI_POS_SENSE_REVIEW_REJECTED'), G7_DOUBLE_REFUSAL);
});

test('a failure never retires: missing review, exception text, identity problem, diagnose-only', () => {
  assert.equal(retireReasonOf({ kind: 'lexeme', g7Old: g7('AI_POS_SENSE_REVIEW_MISSING') }, 'AI_POS_SENSE_REVIEW_REJECTED'), null);
  assert.equal(retireReasonOf({ kind: 'lexeme', g7Old: g7('AI_POS_SENSE_REVIEW_REJECTED') }, 'Error: upstream timeout'), null);
  assert.equal(retireReasonOf({ kind: 'lexeme', g7Old: g7('AI_POS_SENSE_REVIEW_REJECTED') }, undefined), null);
  assert.equal(retireReasonOf({ kind: 'lexeme', g7Old: g7('AI_POS_SENSE_REVIEW_REJECTED') }, 'AI_IDENTITY_MISSING'), null);
  assert.equal(retireReasonOf({ kind: 'lexeme', g7Old: { rows: [], reason: 'old record without code' } }, 'AI_POS_SENSE_REVIEW_REJECTED'), null);
  assert.equal(retireReasonOf({ kind: 'lexeme', diagnoseOnly: true, qualityDiagnostic: diag('NO_OWN_MEANING_FOR_POS') }, 'AI_NO_TRANSLATION_RETURNED'), null);
});

test('worker: G7 records the verdict code; the retire RPC v2 targets the expression and its own card', () => {
  assert.match(index, /code: String\(decisions\.get\(ref\) \?\? ''\) \};/);
  // C-1207-19 stage B: the same arguments through the guarded retirement (basis + the refused content rechecked)
  assert.match(index, /rpc\('d10_retire_refused_ai_content_guarded_v1', \{\s+p_lexeme_id: isExpression \? \(candidate\.lexemeId \?\? null\) : candidate\.id,\s+p_expression_id: isExpression \? candidate\.id : null,/);
});

test('SQL v2: closed reason list, only ai_fallback rows, backup for both kinds, service role only', () => {
  assert.match(sql, /p_reason NOT IN \('NO_OWN_MEANING_FOR_POS', 'ONLY_OTHER_POS_KNOWN', 'NOT_A_FIXED_EXPRESSION', 'G7_OLD_AND_NEW_REFUSED'\)/);
  assert.equal((sql.match(/WHERE lower\(coalesce\([tx]\.source, ''\)\) = 'ai_fallback'/g) ?? []).length, 2);
  assert.equal((sql.match(/INSERT INTO private\.d10_retired_ai_content_v1\(lexeme_id, expression_id, job_id, reason, kind, row_data\)/g) ?? []).length, 2);
  assert.match(sql, /REVOKE ALL ON FUNCTION public\.d10_retire_refused_ai_content_v2\(uuid, uuid, uuid, text\) FROM PUBLIC, anon, authenticated;/);
  assert.match(sql, /ALTER TABLE private\.d10_retired_ai_content_v1 ALTER COLUMN lexeme_id DROP NOT NULL;/);
});
