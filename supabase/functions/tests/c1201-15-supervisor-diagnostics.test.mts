// C-1201-15 (decided 02.12.2026): the supervisor keeps the step detail in the step log and the last real error in
// last_error_kept; after a skipped orchestrator stage items left in source checks get ONE more orchestrator round, then
// the job finishes with their count; the expression AI call names its job (retire history C-1201-07).
// node --experimental-transform-types --test supabase/functions/tests/c1201-15-supervisor-diagnostics.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const read = (p: string) => readFileSync(new URL(p, import.meta.url), 'utf8').replace(/\r\n/g, '\n');
const sup = read('../pipeline-supervisor/index.ts');

test('step log keeps detail (cut to 1500), the other long lists stay out', () => {
  const body = sup.slice(sup.indexOf('function compactResult'), sup.indexOf('function compactResult') + 900);
  assert.ok(!/'promotion_failed_items', 'detail'/.test(body));
  assert.match(body, /if \(key === 'detail'\) \{ out\[key\] = text && text\.length > 1500/);
});

test('the last real error is kept; the marker of the second audit pass and an empty error are not', () => {
  assert.match(sup, /lastError === '__second_pass_incomplete__'\) return \{\};/);
  assert.match(sup, /last_error_kept: lastError\.slice\(0, 2000\), last_error_kept_at:/);
  assert.match(sup, /\.\.\.keptError\(state\.last_error\),/);
  // without the column (SQL not applied yet) the state is saved as before
  assert.match(sup, /\/last_error_kept\/\.test\(safeStringify\(error\)\)\) \{\s+keptErrorColumns = false;/);
});

test('one more orchestrator round after a skipped stage when items wait for promotion; then the count is reported', () => {
  assert.match(sup, /const ORCHESTRATOR_REROUTE_AFTER_SKIP_KEY = '__d10_orchestrator_reroute_after_skip_v1__';/);
  assert.match(sup, /state\.enrichment_offsets\[ORCHESTRATOR_REROUTE_AFTER_SKIP_KEY\] !== 1;\s+if \(rerouteAfterSkip\) \{\s+state\.enrichment_offsets\[ORCHESTRATOR_REROUTE_AFTER_SKIP_KEY\] = 1;\s+delete state\.enrichment_offsets\[ORCHESTRATOR_SKIPPED_KEY\];/);
  assert.match(sup, /unpromotedRemaining > 0 \? \{ unpromoted_items_remaining: unpromotedRemaining \} : \{\}\);/);
});

test('the expression AI call sends job_id like the word call', () => {
  const batch = read('../job-enrichment-batch-worker/index.ts');
  assert.match(batch, /expression_ids:selected\.map\(\(item\)=>item\.expression_id\),job_id:jobId,dry_run:false/);
});
