// C-1207-18 against the REAL SQL (PostgreSQL 16): the supervisor lock with an owner token (20261209130000) - crossing
// claims of cron and kick at the same moment, a late handler after a newer claim, the 120 s minimum; the due open
// continuations; the confirmation before the publish and the closing of continuations of an older basis (20261209140000).
// Needs a local database: C120718_PG_DB=<db> (psql as postgres, the db is reset by the test); skipped otherwise.
// Run: C120718_PG_DB=c18 node --experimental-transform-types --test supabase/functions/tests/c1207-18-lock-pg.test.mts
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { readFileSync } from 'node:fs';

const DB = process.env.C120718_PG_DB;
const mig = (f: string) => readFileSync(new URL(`../../migrations/${f}`, import.meta.url), 'utf8');
const psql = (sql: string) => execFileSync('sudo', ['-u', 'postgres', 'psql', '-d', DB!, '-Atq', '-v', 'ON_ERROR_STOP=1'],
  { input: sql, encoding: 'utf8' }).trim();
const psqlAsync = (sql: string) => new Promise<string>((resolve, reject) => {
  const p = spawn('sudo', ['-u', 'postgres', 'psql', '-d', DB!, '-Atq', '-v', 'ON_ERROR_STOP=1']);
  let out = '', err = ''; p.stdout.on('data', d => out += d); p.stderr.on('data', d => err += d);
  p.on('close', c => c === 0 ? resolve(out.trim()) : reject(new Error(err))); p.stdin.end(sql);
});
const J = '00000000-0000-0000-0000-0000000000a1';
const E1 = '00000000-0000-0000-0000-0000000000e1';
const T = (n: number) => `00000000-0000-0000-0000-0000000000${String(n).padStart(2, '0')}`;

const skip = !DB ? 'C120718_PG_DB not set (needs a local PostgreSQL)' : false;

test('setup: stubs of the live tables + the migrations', { skip }, () => {
  psql(`DROP SCHEMA IF EXISTS private CASCADE; CREATE SCHEMA private; DROP TABLE IF EXISTS public.pipeline_supervisor_state;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated; END IF; END $$;
CREATE TABLE public.pipeline_supervisor_state (job_id uuid PRIMARY KEY, stage text NOT NULL DEFAULT 'orchestrator',
  enrichment_chain_index integer DEFAULT 0, enrichment_offsets jsonb DEFAULT '{}', audit_offset integer DEFAULT 0, last_error text,
  last_error_kept text, last_error_kept_at timestamptz, locked_at timestamptz, updated_at timestamptz DEFAULT now());
CREATE TABLE private.d10_job_enrichment_item_state_v1 (job_id uuid, chain text, item_id uuid DEFAULT gen_random_uuid(),
  expression_id uuid, status text, next_retry_at timestamptz);`);
  const table = mig('20261208140000_d10_c1207_08_review_continuation_v1.sql');
  psql(table.slice(table.indexOf('CREATE TABLE'), table.indexOf('-- the live row of an identity')));
  psql('ALTER TABLE private.d10_ai_review_continuation_v1 ADD COLUMN IF NOT EXISTS refusal_code text;');
  psql(mig('20261209130000_d10_c1207_18_supervisor_lock_token_v1.sql'));
  psql(mig('20261209140000_d10_c1207_18_continuation_confirm_v1.sql'));
});

test('cron and kick claim at the same moment: exactly one token', { skip }, async () => {
  psql(`DELETE FROM public.pipeline_supervisor_state; INSERT INTO public.pipeline_supervisor_state (job_id, stage) VALUES ('${J}', 'enrichment');`);
  // A claims inside a transaction that stays open 1.5 s; B claims meanwhile (waits for A's row lock, then re-checks)
  const a = psqlAsync(`BEGIN; SELECT coalesce(public.d10_supervisor_claim_v2('${J}', 120)::text, 'null'); SELECT pg_sleep(1.5); COMMIT;`);
  await new Promise(r => setTimeout(r, 400));
  const b = psqlAsync(`SELECT coalesce(public.d10_supervisor_claim_v2('${J}', 120)::text, 'null');`);
  const [ra, rb] = await Promise.all([a, b]);
  const tokens = [ra.split('\n')[0], rb].filter(t => t !== 'null');
  assert.equal(tokens.length, 1, `one claim wins (a=${ra} b=${rb})`);
  assert.equal(psql(`SELECT lock_token::text FROM public.pipeline_supervisor_state WHERE job_id='${J}'`), tokens[0]);
});

test('a late handler after a newer claim: renew / save / release refused, the newer lock and state untouched', { skip }, () => {
  psql(`UPDATE public.pipeline_supervisor_state SET locked_at = NULL, lock_token = NULL, enrichment_offsets = '{}' WHERE job_id='${J}';`);
  const t1 = psql(`SELECT public.d10_supervisor_claim_v2('${J}', 120)`);
  assert.equal(psql(`SELECT coalesce(public.d10_supervisor_claim_v2('${J}', 5)::text, 'null')`), 'null', 'stale below 120 s is raised to 120 s');
  psql(`UPDATE public.pipeline_supervisor_state SET locked_at = now() - interval '121 seconds' WHERE job_id='${J}';`);
  const t2 = psql(`SELECT public.d10_supervisor_claim_v2('${J}', 120)`);
  assert.notEqual(t1, t2);
  assert.equal(psql(`SELECT public.d10_supervisor_save_state_v2('${J}', '${t1}', '{"stage":"enrichment","enrichment_offsets":{"x":1}}')`), 'f');
  assert.equal(psql(`SELECT public.d10_supervisor_renew_v2('${J}', '${t1}')`), 'f');
  assert.equal(psql(`SELECT public.d10_supervisor_release_v2('${J}', '${t1}')`), 'f');
  assert.equal(psql(`SELECT lock_token::text || '|' || enrichment_offsets::text FROM public.pipeline_supervisor_state WHERE job_id='${J}'`), `${t2}|{}`);
  assert.equal(psql(`SELECT public.d10_supervisor_save_state_v2('${J}', '${t2}', '{"stage":"enrichment","enrichment_offsets":{"y":1}}')`), 't');
  assert.equal(psql(`SELECT public.d10_supervisor_release_v2('${J}', '${t2}')`), 't');
  psql(`UPDATE public.pipeline_supervisor_state SET stage = 'done' WHERE job_id='${J}';`);
  assert.equal(psql(`SELECT coalesce(public.d10_supervisor_claim_v2('${J}', 120)::text, 'null')`), 'null', 'a finished job is never claimed');
});

test('open continuations: only due, unclaimed, retry items', { skip }, () => {
  psql(`DELETE FROM private.d10_ai_review_continuation_v1; DELETE FROM private.d10_job_enrichment_item_state_v1;`);
  const rows = [  // entity, item status, retry in s, claimed for s
    [T(1), 'retry', -1, null], [T(2), 'retry', 60, null], [T(3), 'processing', null, null], [T(4), 'retry', null, 60], [T(5), 'done', null, null]];
  for (const [e, st, retry, claim] of rows) {
    psql(`INSERT INTO private.d10_job_enrichment_item_state_v1 (job_id, chain, expression_id, status, next_retry_at) VALUES
      ('${J}', 'expression_ai_fallback', '${e}', '${st}', ${retry === null ? 'NULL' : `now() + interval '${retry} seconds'`});
    INSERT INTO private.d10_ai_review_continuation_v1 (job_id, entity_kind, entity_id, path, prefix_key, continuation_key, context_sha,
      missing, policy_version, reviewer, proposal_sha, proposal, context, status, claim_token, claimed_until) VALUES
      ('${J}', 'expression', '${e}', 'generation', 'p${e}', 'k${e}', 's', '{translation_en,translation_ua}', 'pol', '{}', 'x', '{}', '{}', 'open',
       ${claim === null ? 'NULL, NULL' : `gen_random_uuid(), now() + interval '${claim} seconds'`});`);
  }
  assert.equal(psql(`SELECT public.d10_job_open_review_continuations_v1('${J}')::text`), `["${T(1)}"]`);
});

test('confirmation before the publish and the closing of an older basis', { skip }, () => {
  psql(`DELETE FROM private.d10_ai_review_continuation_v1;
    INSERT INTO private.d10_ai_review_continuation_v1 (id, job_id, entity_kind, entity_id, path, prefix_key, continuation_key, context_sha,
      missing, policy_version, reviewer, proposal_sha, proposal, context, status, claim_token, claimed_until) VALUES
     ('${T(91)}', '${J}', 'expression', '${E1}', 'g7', 'p1', 'k1', 'OLD', '{translation_en,translation_ua}', 'pol', '{"m":1}', 's', '{}', '{}', 'reviewed', '${T(81)}', now() + interval '60 s'),
     ('${T(92)}', '${J}', 'expression', '${E1}', 'g7', 'p2', 'k2', 'OLD', '{translation_en,translation_ua}', 'pol', '{"m":1}', 's', '{}', '{}', 'open', NULL, NULL);`);
  const confirm = (tok: string, sha: string) => psql(`SELECT public.d10_ai_review_continuation_confirm_v1('${T(91)}', '${tok}', '${sha}', 120)`);
  assert.equal(confirm(T(81), 'OLD'), 't', 'the owner on the reviewed basis');
  assert.equal(confirm(T(82), 'OLD'), 'f', 'another token');
  assert.equal(confirm(T(81), 'NEW'), 'f', 'another basis');
  psql(`UPDATE private.d10_ai_review_continuation_v1 SET claimed_until = now() - interval '1 s' WHERE id = '${T(91)}'`);
  assert.equal(confirm(T(81), 'OLD'), 'f', 'an expired claim');
  const supersede = (missing: string, sha: string) => psql(`SELECT public.d10_ai_review_continuation_supersede_stale_v1('${J}', 'expression',
    '${E1}', 'g7', '${missing}', 'pol', '{"m":1}', '${sha}')`);
  assert.equal(supersede('{translation_ua,translation_en}', 'OLD'), '0', 'the same basis stays');
  assert.equal(supersede('{example}', 'NEW'), '0', 'other fields stay');
  assert.equal(supersede('{translation_ua,translation_en}', 'NEW'), '2', 'unsorted fields match; both rows of the old basis close');
  assert.equal(psql(`SELECT string_agg(status, ',' ORDER BY id) FROM private.d10_ai_review_continuation_v1`), 'superseded,superseded');
});
