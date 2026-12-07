// C-1207-02 (07.12.2026): a job waiting in the analysis queue (D67) is shown as "queued", not as 0 %.
//   node --experimental-transform-types --test supabase/functions/tests/c1207-02-queue-indicator.test.mts
// get-job-status starts its HTTP server on import and reading.tsx is a React Native screen, so the paths are checked by
// their source; the queue rule is the same list the supervisor takes its job from.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const src = (rel: string) => readFileSync(new URL(rel, import.meta.url), 'utf8').replace(/\r\n/g, '\n');
const status = src('../get-job-status/index.ts');
const supervisor = src('../pipeline-supervisor/index.ts');
const screen = src('../../../app/(tabs)/reading.tsx');

test('the supervisor runs only the first job of get_active_pipeline_jobs (the rule the indicator mirrors)', () => {
  assert.match(supervisor, /const MAX_ACTIVE_ANALYSIS_JOBS = 1;/);
  assert.match(supervisor, /rpc\('get_active_pipeline_jobs'/);
  assert.match(supervisor, /candidateIds\.slice\(0, Math\.min\(MAX_ACTIVE_ANALYSIS_JOBS, MAX_JOBS_PER_TICK\)\)/);
});

test('get-job-status: a job not first in that list answers progress.queue (count only, no other job ids)', () => {
  const block = status.slice(status.indexOf('C-1207-02'), status.indexOf('let chainProgress'));
  assert.ok(block.length > 300);
  assert.match(block, /admin\.rpc\("get_active_pipeline_jobs", \{ p_limit: 200 \}\)/);
  assert.match(block, /if \(position > 0\)/);
  assert.match(block, /waiting: true, ahead: position, running_since: active\[0\]\?\.created_at \?\? null/);
  assert.doesNotMatch(block, /job_id:|ids:/);
  // a finished job does not ask; a read error keeps the old answer
  assert.match(block, /\["completed", "needs_manual_review", "failed", "cancelled"\]/);
  assert.match(block, /queue read failed/);
});

test('reading screen: queued instead of 0 % in the pill and the job window; cleared for a new job', () => {
  assert.match(screen, /const QUEUE_UI=\{/);
  assert.match(screen, /setJobQueue\(progress\?\.queue\?\.waiting\?/);
  assert.match(screen, /\{jobQueue\?`\$\{QUEUE_UI\.pill\[lang\]\} · \$\{jobQueue\.ahead\}`/);
  assert.match(screen, /jobQueue\?QUEUE_UI\.text\[lang\]\(jobQueue\.ahead\)/);
  assert.match(screen, /setJobStage\(null\);\n    setJobQueue\(null\);/);
});

test('the queue texts in the three languages', async () => {
  const start = screen.indexOf('const QUEUE_UI={');
  const body = screen.slice(start, screen.indexOf('};', start) + 2).replace('const QUEUE_UI=', 'return ')
    .replace(/\(n:number\)/g, '(n)');
  const ui = new Function(body)();
  assert.equal(ui.text.ua(1), 'У черзі: спершу завершиться попередній аналіз');
  assert.equal(ui.text.ua(2), 'У черзі: спершу завершиться попередній аналіз (попереду 2)');
  assert.equal(ui.text.en(3), 'Queued: the previous analysis finishes first (3 ahead)');
  assert.equal(ui.text.no(1), 'I kø: den forrige analysen fullføres først');
  assert.deepEqual(ui.pill, { ua: 'черга', en: 'queue', no: 'kø' });
});

// C-1207-03 (07.12.2026): the Check button answers at once (spinner + disabled + haptic) and is wider; the mode switch
// keeps its 44 pt touch height
test('Check button: busy from the tap on, a haptic answer, wider; the switch keeps 44 pt', () => {
  const check = screen.slice(screen.indexOf('async function checkWord(){'), screen.indexOf('async function checkWord(){') + 900);
  assert.match(check, /checkWordBusyRef\.current=true;\n[\s\S]{0,400}setWordLoading\(true\);/);
  assert.match(screen, /import \* as Haptics from "expo-haptics";/);
  assert.match(screen, /Haptics\.impactAsync\(Haptics\.ImpactFeedbackStyle\.Medium\)\.catch\(\(\)=>\{\}\);void checkWord\(\);/);
  assert.match(screen, /minHeight:48,minWidth:window\.width<350\?84:window\.width<400\?104:116/);
  assert.match(screen, /flex:1,flexBasis:0,minWidth:0,height:44,/);
});
