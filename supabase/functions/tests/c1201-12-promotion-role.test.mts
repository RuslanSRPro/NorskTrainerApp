// C-1201-12: the promotion runs as its caller (service_role); the binding is called through an owner-rights public
// entry point, switched on only after a probe AS service_role; unfinished work of a finished job is reported
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
const sql = readFileSync(new URL('../../migrations/20261202180000_d10_c1201_12_promotion_role_and_unfinished_report_v1.sql', import.meta.url), 'utf8')
  .replace(/\r\n/g, '\n');

test('owner-rights public entry point, executable by service_role only', () => {
  assert.match(sql, /CREATE OR REPLACE FUNCTION public\.d10_bind_orphan_expression_items_v1\(p_job_id uuid, p_item_ids uuid\[\]\)\nRETURNS integer LANGUAGE sql SECURITY DEFINER/);
  assert.match(sql, /REVOKE ALL ON FUNCTION public\.d10_bind_orphan_expression_items_v1\(uuid, uuid\[\]\) FROM PUBLIC, anon, authenticated;/);
  assert.match(sql, /GRANT EXECUTE ON FUNCTION public\.d10_bind_orphan_expression_items_v1\(uuid, uuid\[\]\) TO service_role;/);
});

test('the patch is switched on only after the patched promotion passed AS service_role', () => {
  assert.match(sql, /SET LOCAL ROLE service_role;\s+SELECT pg_temp\.c120112_promote_probe\('5bd9b367-324f-4396-8897-9afd805ef86e', 10\)/);
  assert.match(sql, /IF NOT EXISTS \(SELECT 1 FROM c120112_out WHERE step = 'probe as service_role: OK'\) THEN/);
  assert.match(sql, /PERFORM public\.d10_bind_orphan_expression_items_v1\(p_job_id, v_item_ids\);/);
});

test('a finished job reports items left in source_checks and a skipped orchestrator stage (visible, not final)', () => {
  assert.match(sql, /SELECT stuck\.lem, stuck\.k, 'not_processed', 'promotion_not_run', NULL::uuid FROM stuck/);
  assert.match(sql, /WHERE i\.job_id = p_job_id AND i\.current_stage = 'source_checks'\s+AND jb\.status IN \('completed', 'needs_manual_review'\)/);
  assert.match(sql, /key IN \('__d10_orchestrator_skipped_v2__', '__d10_orchestrator_light_v2__'\)/);
  const rule = readFileSync(new URL('../../migrations/20261201220000_d10_c1201_08_final_problems_v1.sql', import.meta.url), 'utf8');
  const fn = rule.slice(rule.indexOf('CREATE OR REPLACE FUNCTION public.d10_problem_is_final_v1'), rule.indexOf('GRANT EXECUTE ON FUNCTION public.d10_problem_is_final_v1'));
  assert.doesNotMatch(fn.replace(/--[^\n]*/g, ''), /'not_processed'|'step_skipped'/);
});
