// C-1123-18: latest Ordbokene check of an expression read in two steps (light sort, then one full row).
import test from 'node:test';
import assert from 'node:assert/strict';
import { latestExpressionCheck } from '../ai-enrichment-worker/expression-source-check.ts';
type Call = { table: string; select?: string; ops: Array<[string, unknown[]]> };
function fakeClient(responses: Array<{ data?: any; error?: any }>) {
  const calls: Call[] = [];
  const client = { from(table: string) {
    const call: Call = { table, ops: [] }; calls.push(call);
    const q: any = {
      select(s: string) { call.select = s; return q; },
      in(...a: unknown[]) { call.ops.push(['in', a]); return q; },
      eq(...a: unknown[]) { call.ops.push(['eq', a]); return q; },
      order(...a: unknown[]) { call.ops.push(['order', a]); return q; },
      limit(...a: unknown[]) { call.ops.push(['limit', a]); return Promise.resolve(responses.shift() ?? { data: [] }); },
    };
    return q;
  } };
  return { client, calls };
}
test('two steps: the sort selects only id, the full row is read by that id', async () => {
  const { client, calls } = fakeClient([{ data: [{ id: 'i1' }, { id: 'i2' }] }, { data: [{ id: 'c9' }] },
    { data: [{ status: 'done', found: true, evidence: { big: 1 } }] }]);
  const row = await latestExpressionCheck(client, 'e1');
  assert.deepEqual(row, { status: 'done', found: true, evidence: { big: 1 } });
  assert.equal(calls.length, 3);
  assert.equal(calls[1].select, 'id');
  assert.deepEqual(calls[1].ops.find(o => o[0] === 'order')?.[1], ['last_checked_at', { ascending: false, nullsFirst: false }]);
  assert.deepEqual(calls[1].ops.find(o => o[0] === 'in')?.[1], ['item_id', ['i1', 'i2']]);
  assert.ok(calls[2].select?.includes('evidence'));
  assert.deepEqual(calls[2].ops.find(o => o[0] === 'eq')?.[1], ['id', 'c9']);
});
test('no items or no check -> undefined (as before)', async () => {
  assert.equal(await latestExpressionCheck(fakeClient([{ data: [] }]).client, 'e1'), undefined);
  assert.equal(await latestExpressionCheck(fakeClient([{ data: [{ id: 'i1' }] }, { data: [] }]).client, 'e1'), undefined);
});
test('history limit and read errors unchanged', async () => {
  await assert.rejects(latestExpressionCheck(fakeClient([{ data: Array.from({ length: 201 }, (_, i) => ({ id: 'i' + i })) }]).client, 'e1'),
    /AI_EXPRESSION_SOURCE_HISTORY_LIMIT/);
  await assert.rejects(latestExpressionCheck(fakeClient([{ data: [{ id: 'i1' }] }, { error: { message: 'x' } }]).client, 'e1'),
    /AI_EXPRESSION_SOURCE_CHECK_READ_FAILED: x/);
  await assert.rejects(latestExpressionCheck(fakeClient([{ data: [{ id: 'i1' }] }, { data: [{ id: 'c1' }] }, { error: { message: 'y' } }]).client, 'e1'),
    /AI_EXPRESSION_SOURCE_CHECK_READ_FAILED: y/);
});
