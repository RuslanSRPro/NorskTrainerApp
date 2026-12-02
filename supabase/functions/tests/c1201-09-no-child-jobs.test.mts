// C-1201-09 (decided 02.12.2026): no child jobs; parked synonyms are run manually as an ordinary analysis
// node --experimental-transform-types --test supabase/functions/tests/c1201-09-no-child-jobs.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
const read = (p: string) => readFileSync(new URL(p, import.meta.url), 'utf8').replace(/\r\n/g, '\n');
const sql = read('../../migrations/20261202090000_d10_c1201_09_no_child_jobs_v1.sql');
const reading = read('../../../app/(tabs)/reading.tsx');
const api = read('../../../services/api.ts');

test('the dispatcher parks instead of opening a child job; the anchor must match exactly once', () => {
  assert.match(sql, /'-- the child job is created with the first target that needs work\\s\*\\n\\s\*IF v_job IS NULL THEN\.\*\?RETURNING id INTO v_job;/);
  assert.match(sql, /IF v_n <> 1 THEN RAISE EXCEPTION 'C120109_DISPATCH_ANCHOR_MATCHES_%', v_n;/);
  assert.match(sql, /'stage2_unfinished_reason', 'no_child_job_manual_only'\),\s+updated_at = now\(\)\s+WHERE c\.dispatch_status = 'pending'/);
});

test('the head-word function never inserts a job and parks both kinds of resolver rows', () => {
  const fn = sql.slice(sql.indexOf('CREATE OR REPLACE FUNCTION public.d10_expr_resolver_parent_jobs_v1'),
    sql.indexOf('-- 4) manual run from the app'));
  assert.doesNotMatch(fn, /INSERT INTO public\.lexeme_processing_jobs/);
  assert.match(fn, /'resolver', 'head_word_needed'/);
  assert.match(fn, /'resolver', 'word_without_card'/);
  assert.match(fn, /NOT public\.d10_resolution_owned_v1\(r\.norm_text, 'expression'\)/);
  assert.match(fn, /NOT public\.d10_resolution_owned_v1\(r\.norm_text, 'lexeme'\)/);
});

test('a manual run marks the candidates with its job; the end of that job gives them back to the dispatcher', () => {
  assert.match(sql, /jsonb_build_object\('manual_rerun_job', p_job_id, 'manual_rerun_at', now\(\)\)/);
  assert.match(sql, /WHERE c\.verification_evidence ->> 'manual_rerun_job' = p_job_id::text/);
  assert.match(sql, /AND v_owner IS DISTINCT FROM auth\.uid\(\) THEN\s+RAISE EXCEPTION 'JOB_NOT_OWNED'/);
});

test('report: parked synonyms are synonym_unfinished; a review refusal of this job is a root of final rows', () => {
  assert.match(sql, /SELECT parked\.txt, parked\.k, 'synonym_unfinished', parked\.why, NULL::uuid FROM parked/);
  assert.match(sql, /FROM private\.d10_ai_review_rejections_v1 rr\s+WHERE rr\.job_id = p_job_id AND public\.d10_problem_is_final_v1\(rr\.reason, NULL\)/);
});

test('the app button runs the chosen synonyms as an ordinary analysis (no child-job RPC)', () => {
  const fn = reading.slice(reading.indexOf('async function rerunSynonymProblems'), reading.indexOf('async function rerunProblemCards'));
  assert.match(fn, /await saveSelectedWordsToDatabase\(words\)/);
  assert.match(fn, /await markSynonymsRerunByAnalysis\(ids,jobId\)/);
  assert.match(fn, /recordAnalysis\(\{jobId,kind:"word",mode:"audit"/);
  assert.doesNotMatch(fn, /rerunSynonymCandidates/);
  assert.match(api, /rpc\('d10_synonym_rerun_by_analysis_v1', \{ p_candidate_ids: candidateIds, p_job_id: jobId \}\)/);
});
