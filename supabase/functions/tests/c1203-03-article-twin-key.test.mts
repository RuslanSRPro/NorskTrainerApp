import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolveCatalogKey } from '../_shared/catalog-key.ts';

const read = (p: string) => readFileSync(new URL(p, import.meta.url), 'utf8');

test('resolveCatalogKey asks the database and returns its answer', async () => {
  const calls: Array<[string, unknown]> = [];
  const client = { rpc: async (fn: string, args: Record<string, unknown>) => { calls.push([fn, args]); return { data: 'en glad laks', error: null }; } };
  assert.equal(await resolveCatalogKey(client, 'glad laks'), 'en glad laks');
  assert.deepEqual(calls, [['d10_catalog_resolve_key_v1', { p_key: 'glad laks' }]]);
});

test('resolveCatalogKey keeps the key when the database has no answer, fails or throws', async () => {
  assert.equal(await resolveCatalogKey({ rpc: async () => ({ data: null, error: null }) }, 'glad laks'), 'glad laks');
  assert.equal(await resolveCatalogKey({ rpc: async () => ({ data: '  ', error: null }) }, 'glad laks'), 'glad laks');
  assert.equal(await resolveCatalogKey({ rpc: async () => ({ data: 'x', error: { message: 'no function' } }) }, 'glad laks'), 'glad laks');
  assert.equal(await resolveCatalogKey({ rpc: async () => { throw new Error('network'); } }, 'glad laks'), 'glad laks');
  assert.equal(await resolveCatalogKey({ rpc: async () => ({ data: 'zzz', error: null }) }, ''), '');
});

test('the three Edge Function writers look the row up by the resolved key', () => {
  for (const [file, key] of [
    ['../ordbokene-expression-promotion-worker/index.ts', 'normalizedKey'],
    ['../expression-candidate-promoter/index.ts', 'normalizedTarget'],
    ['../ordbokene-lexeme-pipeline-worker/index.ts', 'normalized'],
  ] as const) {
    const src = read(file);
    assert.match(src, /from '\.\.\/_shared\/catalog-key\.ts'/, file);
    assert.ok(src.includes(`resolveCatalogKey(supabase as any, ${key})`), file);
    assert.ok(src.includes(".eq('normalized_key', lookupKey)"), file);
  }
});

test('migration: pure twin function, lookup, service-only wrapper, anchored bind patch, probe', () => {
  const sql = read('../../migrations/20261203120000_d10_c1203_03_article_twin_key_v1.sql');
  for (const needle of [
    'private.d10_article_twin_keys_v1', 'private.d10_catalog_resolve_key_v1', 'public.d10_catalog_resolve_key_v1',
    'GRANT EXECUTE ON FUNCTION public.d10_catalog_resolve_key_v1(text) TO service_role',
    '$a$v_id := v_c.existing_id;$a$', 'C120303_PROBE_FAILED', "position('C-1203-03' in d) > 0",
  ]) assert.ok(sql.includes(needle), needle);
  // the exact key is tried first, a single twin only, the base must be at least two words
  assert.match(sql, /WHERE e\.normalized_key = p_key\) THEN RETURN p_key/);
  assert.match(sql, /cardinality\(found\) = 1/);
  assert.match(sql, /IF k ~ '\[\[:space:\]\]' THEN RETURN ARRAY\[k\]/);
  assert.doesNotMatch(sql, /UPDATE public\.expression_catalog|DELETE FROM/i);
});
