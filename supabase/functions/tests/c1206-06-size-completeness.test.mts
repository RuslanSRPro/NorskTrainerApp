// C-1206-06 (item 5): the size of a job changes the number of portions, never the completeness. A fake PostgREST:
// at most 1000 rows per answer (max_rows, also for .limit(2000)), and a URL limit for .in() lists.
// node --experimental-transform-types --test supabase/functions/tests/c1206-06-size-completeness.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { readAllByKey, readAllIn, PAGE_ROWS } from '../_shared/paged-read.ts';

type Row = { id: string; owner: string; status: string };
const MAX_ROWS = 1000;
const URL_LIMIT = 8000;
const uuid = (n: number) => `00000000-0000-4000-8000-${n.toString(16).padStart(12, '0')}`;

// a minimal thenable query builder over an in-memory table
function table(rows: Row[], hooks: { onPage?: (n: number) => void; failAt?: number } = {}) {
  let calls = 0;
  const from = () => {
    const f: { gt?: string; ins?: { col: keyof Row; list: string[] }; eq?: [keyof Row, string]; limit?: number } = {};
    const q: any = {
      gt: (_c: string, v: string) => { f.gt = v; return q; },
      in: (col: keyof Row, list: string[]) => { f.ins = { col, list }; return q; },
      eq: (col: keyof Row, v: string) => { f.eq = [col, v]; return q; },
      order: () => q,
      limit: (n: number) => { f.limit = n; return q; },
      then: (resolve: any) => {
        calls++;
        hooks.onPage?.(calls);
        if (hooks.failAt === calls) return resolve({ data: null, error: { message: 'connection reset' } });
        if (f.ins && f.ins.list.join(',').length > URL_LIMIT) return resolve({ data: null, error: { message: 'URI too long' } });
        let out = rows.filter((r) => (!f.gt || r.id > f.gt) && (!f.ins || f.ins.list.includes(r[f.ins.col]))
          && (!f.eq || r[f.eq[0]] === f.eq[1])).sort((a, b) => a.id.localeCompare(b.id));
        out = out.slice(0, Math.min(f.limit ?? Infinity, MAX_ROWS));
        return resolve({ data: out, error: null });
      },
    };
    return q;
  };
  return { from, calls: () => calls };
}
const byKey = (t: ReturnType<typeof table>) => readAllByKey((after, size) => {
  let q = t.from().eq('status', 'open').order('id').limit(size);
  if (after) q = q.gt('id', after);
  return q;
}, (r: Row) => r.id);
const rowsOf = (n: number, owner = (i: number) => `o${i}`) =>
  Array.from({ length: n }, (_, i) => ({ id: uuid(i + 1), owner: owner(i), status: 'open' }));

for (const n of [999, 1000, 1001, 2001]) {
  test(`${n} rows: all read exactly once (the old one request / .limit(2000) gave ${Math.min(n, MAX_ROWS)})`, async () => {
    const t = table(rowsOf(n));
    const got = await byKey(t);
    assert.equal(got.length, n);
    assert.equal(new Set(got.map((r) => r.id)).size, n);
    assert.equal(t.calls(), Math.floor(n / PAGE_ROWS) + 1);
  });
}

test('a page error is an error, never a partial list marked complete', async () => {
  const t = table(rowsOf(1200), { failAt: 2 });
  await assert.rejects(byKey(t), /PAGED_READ_FAILED: connection reset/);
});

test('repeat after a failed portion reads everything (safe to repeat)', async () => {
  const data = rowsOf(1200);
  await assert.rejects(byKey(table(data, { failAt: 2 })));
  assert.equal((await byKey(table(data))).length, 1200);
});

test('a row changing status between pages does not shift the others (key continuation, not offset)', async () => {
  const data = rowsOf(1500);
  const t = table(data, { onPage: (n) => { if (n === 2) data[10].status = 'done'; } });   // leaves the set mid-read
  const got = await byKey(t);
  assert.equal(got.length, 1500);   // row 10 was read on page 1; no row after the cursor was skipped
  // the offset way would skip one row of page 2: shown for contrast
  data[10].status = 'open';
  const all = data.filter((r) => r.status === 'open').sort((a, b) => a.id.localeCompare(b.id));
  const offsetPage2 = all.filter((r, i) => i !== 10).slice(PAGE_ROWS, 2 * PAGE_ROWS);
  assert.notEqual(offsetPage2[0].id, all[PAGE_ROWS].id);
});

test('a new row with a UUID before the cursor is NOT read: a key continuation needs a fixed set (documented limit)', async () => {
  const data = rowsOf(1200).map((r, i) => ({ ...r, id: uuid((i + 1) * 2) }));
  const t = table(data, { onPage: (n) => { if (n === 2) data.push({ id: uuid(1), owner: 'new', status: 'open' }); } });
  const got = await byKey(t);
  assert.equal(got.some((r) => r.owner === 'new'), false);
  assert.equal(got.length, 1200);
});

test('many rows per ID (translations of 50 cards x 30) and a long ID list: chunks + pages, all rows', async () => {
  const ids = Array.from({ length: 400 }, (_, i) => `card-${uuid(i + 1)}`);
  const data: Row[] = [];
  let k = 0;
  for (const owner of ids) for (let j = 0; j < 30; j++) data.push({ id: uuid(++k), owner, status: 'open' });
  const t = table(data);
  // the old way: one .in() with all 400 IDs fails on the URL; even 50 IDs give 1500 rows > max_rows
  await new Promise<void>((done) => t.from().in('owner', ids).then((r: any) => { assert.match(r.error.message, /URI too long/); done(); }));
  const got = await readAllIn(ids, (chunk, after, size) => {
    let q = t.from().in('owner', chunk).order('id').limit(size);
    if (after) q = q.gt('id', after);
    return q;
  }, (r: Row) => r.id);
  assert.equal(got.length, 400 * 30);
  assert.equal(new Set(got.map((r) => r.id)).size, 400 * 30);
});
