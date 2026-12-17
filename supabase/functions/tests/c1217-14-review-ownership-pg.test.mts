// C-1217-14: the leases of the migration 20261218100000 in a real PostgreSQL, with sessions that run at the same time.
// Needs a local database: C121618_PG_DB=<db> (psql as postgres); skipped otherwise.
// Run: C121618_PG_DB=c18 node --experimental-transform-types --test supabase/functions/tests/c1217-14-review-ownership-pg.test.mts
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { execFile, execFileSync } from 'node:child_process';

const DB = process.env.C121618_PG_DB; const skip = !DB ? 'C121618_PG_DB not set (needs a local PostgreSQL)' : false;
const sql = readFileSync(new URL('../../migrations/20261218100000_d10_c1217_14_review_ownership.sql', import.meta.url), 'utf8').replace(/\r/g, '');
const args = (q: string) => ['-u', 'postgres', 'psql', '-d', DB!, '-v', 'ON_ERROR_STOP=1', '-Atqc', q];
const run = (q: string) => execFileSync('sudo', args(q), { encoding: 'utf8' }).trim();
const at = (q: string) => new Promise<string>((ok, no) => execFile('sudo', args(q), (e, out) => e ? no(e) : ok(out.trim())));
const uuid = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const acquire = (kind: string, key: string | null, token: string, ttl = 60) => `select d10_ai_lease_acquire_v1('${kind}', ${key === null ? 'null' : `'${key}'`}, '${token}', ${ttl})`;
const prepare = () => {
  run(`create schema if not exists private; do $$ begin create role anon; exception when duplicate_object then null; end $$;
    do $$ begin create role authenticated; exception when duplicate_object then null; end $$; do $$ begin create role service_role; exception when duplicate_object then null; end $$`);
  const parts = [sql.slice(sql.indexOf('CREATE TABLE'), sql.indexOf('REVOKE ALL ON private')), ...['acquire', 'keep', 'release'].map((n) => {
    const i = sql.indexOf(`CREATE OR REPLACE FUNCTION public.d10_ai_lease_${n}_v1`); return sql.slice(i, sql.indexOf('END $fn$;', i) + 9); })];
  run(parts.join('\n')); run('truncate private.d10_ai_lease_v1');
};

test('twelve sessions at once: exactly two get a high review place, exactly one the same card', { skip }, async () => {
  prepare();
  for (let round = 0; round < 5; round++) {
    run('truncate private.d10_ai_lease_v1');
    const high = await Promise.all(Array.from({ length: 12 }, (_, i) => at(acquire('high_review', null, uuid(i)))));
    assert.equal(high.filter((x) => JSON.parse(x).acquired).length, 2);
    const work = await Promise.all(Array.from({ length: 8 }, (_, i) => at(acquire('work', 'card', uuid(i)))));
    assert.equal(work.filter((x) => JSON.parse(x).acquired).length, 1);
    assert.ok(work.filter((x) => !JSON.parse(x).acquired).every((x) => JSON.parse(x).retry_after_s > 50));
  }
});
test('a term that ended frees the place; the late holder can neither keep nor release it', { skip }, () => {
  prepare();
  const key = JSON.parse(run(acquire('work', 'card', uuid(1)))).key;
  run(`update private.d10_ai_lease_v1 set leased_until = clock_timestamp() - interval '1 second'`);
  assert.equal(JSON.parse(run(acquire('work', 'card', uuid(2)))).acquired, true);
  assert.equal(run(`select d10_ai_lease_keep_v1('${key}', '${uuid(1)}', 60)`), 'f'); assert.equal(run(`select d10_ai_lease_release_v1('${key}', '${uuid(1)}')`), 'f');
  assert.equal(JSON.parse(run(acquire('work', 'card', uuid(3)))).acquired, false, 'still held by the second one');
  assert.equal(run(`select d10_ai_lease_release_v1('${key}', '${uuid(2)}')`), 't'); assert.equal(JSON.parse(run(acquire('work', 'card', uuid(3)))).acquired, true);
  assert.equal(JSON.parse(run(acquire('work', 'another card', uuid(3)))).acquired, true);
});
test('an unknown kind, an empty key or a wrong term is an error, never a place', { skip }, () => {
  prepare();
  for (const q of [acquire('other', 'x', uuid(1)), acquire('work', '', uuid(1)), acquire('work', null, uuid(1)), acquire('work', 'x', uuid(1), 0)]) assert.throws(() => run(q));
});
test('C-1217-15: the earlier holder extends an expired term only while nobody has had the place since; a race has one winner', { skip }, async () => {
  prepare();
  const expire = () => run(`update private.d10_ai_lease_v1 set leased_until = clock_timestamp() - interval '1 second'`);
  const key = JSON.parse(run(acquire('work', 'card', uuid(1)))).key, keep = `select d10_ai_lease_keep_v1('${key}', '${uuid(1)}', 60)`;
  expire(); assert.equal(run(keep), 't'); assert.equal(JSON.parse(run(acquire('work', 'card', uuid(2)))).acquired, false, 'then the place is taken again');
  for (let i = 0; i < 25; i++) {
    run('truncate private.d10_ai_lease_v1'); run(acquire('work', 'card', uuid(1))); expire();
    const [kept, taken] = await Promise.all([at(keep), at(acquire('work', 'card', uuid(2)))]);
    assert.notEqual(kept === 't', JSON.parse(taken).acquired, `round ${i}: exactly one of the two holds the place`);
  }
  run('truncate private.d10_ai_lease_v1'); run(acquire('work', 'card', uuid(1))); expire(); run(acquire('work', 'card', uuid(2))); run(`select d10_ai_lease_release_v1('${key}', '${uuid(2)}')`);
  assert.equal(run(keep), 'f', 'the other one came and finished: the earlier holder learns it');
});
