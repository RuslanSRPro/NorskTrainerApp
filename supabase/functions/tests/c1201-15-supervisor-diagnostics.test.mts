// C-1201-15 (decided 02.12.2026): the supervisor keeps the step detail in the step log and the last real error in
// last_error_kept; after a skipped orchestrator stage items left in source checks get ONE more orchestrator round, then
// the job finishes with their count; the expression AI call names its job (retire history C-1201-07).
// node --experimental-transform-types --test supabase/functions/tests/c1201-15-supervisor-diagnostics.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { clearInfraWait } from '../_shared/d10-supervisor-infra-wait.ts';
import { familyReportFlags } from '../_shared/d10-supervisor-report-flags.ts';

const read = (p: string) => readFileSync(new URL(p, import.meta.url), 'utf8').replace(/\r\n/g, '\n');
const sup = read('../pipeline-supervisor/index.ts');

test('stage 2 archives stage 1 degradation and starts with fresh retries only once', () => {
  const transition = sup.split('state.enrichment_offsets[STAGE2_STARTED_KEY] = Date.now();')[1].split('resetChainsForStage2(state);')[0];
  const keys = ['ORCHESTRATOR_LIGHT_KEY','ORCHESTRATOR_SKIPPED_KEY','ORCHESTRATOR_REROUTE_AFTER_SKIP_KEY','ORCHESTRATOR_RETRY_KEY'];
  const offsets: Record<string, number> = Object.fromEntries(keys.map(key => [key, 1]));
  offsets.unrelated = 42;
  // C-1204-02: the transition also ends an infrastructure wait of stage 1 (clearInfraWait)
  offsets.__d10_infra_wait_since_ms_v1__ = 1; offsets.__d10_infra_wait_until_ms_v1__ = 2; offsets.__d10_infra_wait_step_v1__ = 3;
  new Function('state', ...keys, 'clearInfraWait', transition)({enrichment_offsets: offsets}, ...keys, clearInfraWait);
  assert.deepEqual(offsets, {unrelated:42, stage1_orchestrator_light_mode:1, stage1_orchestrator_skipped:1});
  assert.equal(sup.split('delete offsets[ORCHESTRATOR_REROUTE_AFTER_SKIP_KEY]').length, 2);
});

test('step log keeps detail (cut to 1500), the other long lists stay out', () => {
  const body = sup.slice(sup.indexOf('function compactResult'), sup.indexOf('function compactResult') + 900);
  assert.ok(!/'promotion_failed_items', 'detail'/.test(body));
  assert.match(body, /if \(key === 'detail'\) \{ out\[key\] = text && text\.length > 1500/);
});

test('the last real error is kept; the marker of the second audit pass and an empty error are not', () => {
  assert.match(sup, /lastError === '__second_pass_incomplete__'\) return \{\};/);
  assert.match(sup, /last_error_kept: lastError\.slice\(0, 2000\), last_error_kept_at:/);
  assert.match(sup, /\.\.\.keptError\(state\.last_error\),/);
  // C-1207-18: the state is written only by the lock owner through d10_supervisor_save_state_v2 (it writes the kept
  // columns; their existence is proven by that function's migration) - the unowned upsert fallback is gone
  assert.match(sup, /supabase\.rpc\('d10_supervisor_save_state_v2',\s+\{ p_job_id: state\.job_id, p_token: run\.token, p_row: columns \}\)/);
  assert.doesNotMatch(sup, /from\('pipeline_supervisor_state'\)\.upsert/);
});

// C-1204-02 replaced the ONE round after a skipped stage by at most MAX_AUDIT_REROUTES (2) returns per job; an older
// job that already used its round after a skip counts as having used them all.
test('at most 2 returns from the audit per job; the exhausted mark of the stage is lifted for that round; the count is reported', () => {
  assert.match(sup, /const ORCHESTRATOR_REROUTE_AFTER_SKIP_KEY = '__d10_orchestrator_reroute_after_skip_v1__';/);
  assert.match(sup, /const AUDIT_REROUTE_COUNT_KEY = '__d10_audit_reroute_count_v1__';\s+const MAX_AUDIT_REROUTES = 2;/);
  assert.match(sup, /const reroutesDone = state\.enrichment_offsets\[ORCHESTRATOR_REROUTE_AFTER_SKIP_KEY\] === 1\s+\? MAX_AUDIT_REROUTES : Number\(state\.enrichment_offsets\[AUDIT_REROUTE_COUNT_KEY\] \?\? 0\);/);
  assert.match(sup, /if \(unpromotedRemaining > 0 && reroutesDone < MAX_AUDIT_REROUTES && !legacySkipped\) \{\s+state\.enrichment_offsets\[AUDIT_REROUTE_COUNT_KEY\] = reroutesDone \+ 1;\s+delete state\.enrichment_offsets\[state\.enrichment_offsets\[STAGE2_KEY\] === 1\s+\? ORCHESTRATOR_EXHAUSTED_STAGE2_KEY : ORCHESTRATOR_EXHAUSTED_STAGE1_KEY\];/);
  assert.match(sup, /unpromotedRemaining > 0 \? \{ unpromoted_items_remaining: unpromotedRemaining \} : \{\}\);/);
});

test('C-1204-05: the report family flags agree when the stage-2 orchestrator is exhausted or the family step failed', () => {
  // stage-2 orchestrator exhausted before the family step failed 3 times
  assert.deepEqual(familyReportFlags({ stage2: true, familySkipped: false, stage2Exhausted: true }),
    { family_injection_skipped: true, stage2_family_injection_skipped: true });
  // the family step failed 3 times
  assert.deepEqual(familyReportFlags({ stage2: true, familySkipped: true, stage2Exhausted: false }),
    { family_injection_skipped: true, stage2_family_injection_skipped: true });
  // nothing skipped
  assert.deepEqual(familyReportFlags({ stage2: true, familySkipped: false, stage2Exhausted: false }),
    { family_injection_skipped: false, stage2_family_injection_skipped: false });
  // stage 1 only (family is not injected in stage 1): the stage-2 field stays false
  assert.deepEqual(familyReportFlags({ stage2: false, familySkipped: true, stage2Exhausted: false }),
    { family_injection_skipped: true, stage2_family_injection_skipped: false });
  assert.match(sup, /family_injection_skipped: familyFlags\.family_injection_skipped,/);
  assert.match(sup, /stage2_family_injection_skipped: familyFlags\.stage2_family_injection_skipped,/);
});

test('the expression AI call sends job_id like the word call', () => {
  const batch = read('../job-enrichment-batch-worker/index.ts');
  assert.match(batch, /expression_ids:selected\.map\(\(item\)=>item\.expression_id\),job_id:jobId,dry_run:false/);
});

test('C-1201-16: back from the audit to the orchestrator the chains, pages, admission and audit start again', () => {
  const i = sup.indexOf('could not resume job with unpromoted items');
  const block = sup.slice(i, i + 1200);
  assert.match(block, /resetChainsForStage2\(state\);\s+await saveState\(state\);/);
  // resetChainsForStage2 clears the chain pages and sets the chain pointer to the first chain
  const reset = sup.slice(sup.indexOf('function resetChainsForStage2'), sup.indexOf('function resetChainsForStage2') + 1200);
  assert.match(reset, /for \(const chain of ENRICHMENT_CHAINS\) delete state\.enrichment_offsets\[chain\];/);
  assert.match(reset, /state\.enrichment_chain_index = 0;/);
  assert.match(reset, /state\.stage = 'orchestrator';/);
});
