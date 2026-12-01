// C-1201-08 (decided 01.12.2026): final (hopeless) problems hidden behind a checkbox; ONE server rule
// node --experimental-transform-types --test supabase/functions/tests/c1201-08-final-problems.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { markFinalReviewItems } from '../_shared/problem-list-policy.ts';
import { finalToggleLabel } from '../../../constants/reviewReasons.ts';
const read = (p: string) => readFileSync(new URL(p, import.meta.url), 'utf8').replace(/\r\n/g, '\n');
const sql = read('../../migrations/20261201220000_d10_c1201_08_final_problems_v1.sql');
const status = read('../get-job-status/index.ts');
const api = read('../../../services/api.ts');
const reading = read('../../../app/(tabs)/reading.tsx');
const history = read('../../../components/AnalysisHistory.tsx');

test('gate and translation items take the mark of their problem row; no row = visible', () => {
  const items: any[] = [
    { kind: 'gate', word: 'Xyz', code: 'AMBIGUOUS_POS_WITHOUT_ARTICLE' },
    { kind: 'gate', word: 'abc', code: 'NO_CONFIRMED_WHOLE_UNIT_REGISTRATION' },
    { kind: 'translation', lexeme_id: 'L1', code: 'TRANSLATION_REVIEW' },
    { kind: 'translation', lexeme_id: 'L9', code: 'TRANSLATION_REVIEW' },
    { kind: 'problem', lexeme_id: 'L2', code: 'no_example', final: true },
    { kind: 'problem', lexeme_id: 'L3', code: 'enrichment_error' },
  ];
  markFinalReviewItems(items, [
    { lemma: 'xyz', reason: 'pos_unconfirmed', detail: 'AMBIGUOUS_POS_WITHOUT_ARTICLE', is_final: true },
    { lemma: 'abc', reason: 'not_confirmed', detail: 'NO_CONFIRMED_WHOLE_UNIT_REGISTRATION', is_final: false },
    { lemma: 'frisk', reason: 'ai_rejected', detail: '{}', lexeme_id: 'L1', is_final: true },
    { lemma: 'bare', reason: 'example_reserve', detail: '{}', lexeme_id: 'L9', is_final: true },
  ]);
  assert.deepEqual(items.map((x) => x.final), [true, false, true, false, true, false]);
});

test('without v2 (no is_final) nothing is final', () => {
  const items: any[] = [{ kind: 'gate', word: 'xyz', code: 'AMBIGUOUS_POS_WITHOUT_ARTICLE' }];
  markFinalReviewItems(items, [{ lemma: 'xyz', reason: 'pos_unconfirmed', detail: 'AMBIGUOUS_POS_WITHOUT_ARTICLE' }]);
  assert.equal(items[0].final, false);
});

test('one rule in SQL: decisions, no part of speech and reserves are final; failures and open work are not', () => {
  const rule = sql.slice(sql.indexOf('CREATE OR REPLACE FUNCTION public.d10_problem_is_final_v1'), sql.indexOf('GRANT EXECUTE ON FUNCTION public.d10_problem_is_final_v1'));
  for (const r of ['ai_rejected', 'ai_example_rejected', 'ai_example_highlight', 'ai_main_sense_undetermined', 'pos_unconfirmed',
    'example_reserve', 'TRANSLATION_REVIEW', 'AI_NO_TRANSLATION_RETURNED', 'AMBIGUOUS_POS_WITHOUT_ARTICLE']) assert.match(rule, new RegExp(`'${r}'`));
  for (const r of ['enrichment_error', 'step_skipped', 'check_incomplete', 'not_processed', 'expression_card_unpublished',
    'ordbokene_label_unclassified', 'synonym_unfinished', 'no_unique_article', 'SELECTED_BM_ARTICLE_REQUIRED']) {
    assert.doesNotMatch(rule.replace(/--[^\n]*/g, ''), new RegExp(`'${r}'`), r);
  }
  // consequences of a final decision of the same card; never the reference card without translation
  assert.match(sql, /coalesce\(r\.detail, ''\) NOT LIKE 'reference card:%'/);
  // new versions only; grants copied from the replaced version
  assert.match(sql, /\['public\.get_job_problem_items_v1\(uuid\)', 'public\.get_job_problem_items_v2\(uuid\)'\]/);
  assert.match(sql, /EXECUTE format\('REVOKE ALL ON FUNCTION %s FROM PUBLIC', v_new\)/);
});

test('get-job-status and the app use the new versions with a fallback to the old ones', () => {
  assert.match(status, /"get_job_problem_items_v2"[\s\S]{0,400}"get_job_problem_items_v1"/);
  assert.match(status, /final: row\.is_final === true \}\);\s+\}\s+markFinalReviewItems\(reviewItems/);
  assert.match(api, /rpc\('get_job_problem_items_v2'[\s\S]{0,300}rpc\('get_job_problem_items_v1'/);
  assert.match(api, /rpc\('d10_problem_cards_v6'[\s\S]{0,400}rpc\('d10_problem_cards_v5'/);
  assert.match(api, /rpc\('d10_problem_cards_count_v5'/);
});

test('the checkbox is off by default in all three places and shows the number of final items', () => {
  assert.match(reading, /const \[showFinalProblems,setShowFinalProblems\]=useState\(false\);/);
  assert.match(reading, /const \[showFinalJob,setShowFinalJob\]=useState\(false\);/);
  assert.match(history, /const \[showFinal, setShowFinal\] = useState\(false\);/);
  assert.match(reading, /showFinalJob&&jobExampleReserves\.length>0/);
  assert.equal(finalToggleLabel(3, false, 'ua'), '☐ Показати остаточні (3)');
  assert.equal(finalToggleLabel(3, true, 'en'), '☑ Show final (3)');
});
