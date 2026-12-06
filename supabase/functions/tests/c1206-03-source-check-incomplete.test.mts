// C-1206-03 (decided 06.12.2026): a source that did not answer is asked again (failed -> retry_scheduled) and after its
// attempts is never read as "not in the source". Network replaced before the modules are imported (P04).
// node --experimental-transform-types --test supabase/functions/tests/c1206-03-source-check-incomplete.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';

(globalThis as any).Deno ??= { env: { get: (k: string) => ({ SUPABASE_URL: 'https://x.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 'k' } as any)[k] } };
type Route = (url: string) => Response | Promise<Response>;
let route: Route = () => new Response('', { status: 404 });
globalThis.fetch = (async (input: any) => {
  const url = String(input?.url ?? input);
  if (url.includes('/rpc/d10_naob_request_slot_v1')) return new Response(JSON.stringify({ allowed: true }), { status: 200, headers: { 'content-type': 'application/json' } });
  return await route(url);
}) as typeof fetch;

const { normalizeSourceLookupResult, sourceCheckIncomplete } = await import('../lexical-worker/adapters.ts');
const { checkLexinLive } = await import('../verification/adapters/lexin.ts');
const { checkWiktionaryLive } = await import('../verification/adapters/wiktionary.ts');
const { checkNAOBLive } = await import('../verification/adapters/naob.ts');

const base = { checked: true, registered_entry: false, whole_unit_match: false, component_match: false, usage_match: false, urls: [], evidence_label: 'x' };

test('normalize: not_checked / check_incomplete -> failed (retried), not partial', () => {
  const a: any = normalizeSourceLookupResult({ ...base, source: 'NAOB', found: false, quality: 'not_checked',
    raw_preview: { check_incomplete: true, incomplete_reason: 'naob_unavailable' } } as any);
  assert.equal(a.status, 'failed'); assert.equal(a.quality, 'error'); assert.match(a.error, /^CHECK_INCOMPLETE:naob_unavailable/);
  assert.equal(a.evidence.check_incomplete, true); assert.equal(a.evidence.original_quality, 'not_checked');
  const b: any = normalizeSourceLookupResult({ ...base, source: 'Språkrådet', found: false, quality: 'not_checked' } as any);
  assert.equal(b.status, 'failed');
  assert.equal(sourceCheckIncomplete({ ...base, source: 'NAOB', found: false, quality: 'not_found' } as any), null);
});

test('normalize: a complete "not found" stays partial / not_found; an error stays failed', () => {
  const a: any = normalizeSourceLookupResult({ ...base, source: 'Lexin', found: false, quality: 'not_found' } as any);
  assert.equal(a.status, 'partial'); assert.equal(a.quality, 'not_found'); assert.equal(a.error, null);
  const b: any = normalizeSourceLookupResult({ ...base, source: 'Lexin', found: false, quality: 'error', error: 'HTTP 500' } as any);
  assert.equal(b.status, 'failed');
});

test('Lexin: one dictionary times out (not an HTTP text), the other answers nothing -> unfinished, not "no match"', async () => {
  route = (url) => { if (url.includes('ukrainsk')) throw new Error('The signal has been aborted'); return new Response('[]', { status: 200 }); };
  const r: any = await checkLexinLive('glimt', 'glimt', 'noun');
  assert.equal(r.quality, 'error');
});

test('Lexin: one dictionary failed, the other has only a usage signal -> unfinished (the entry may be in the unread one)', async () => {
  route = (url) => {
    if (url.includes('ukrainsk')) throw new Error('network error');
    return new Response(JSON.stringify({ result: [[{ id: '1', type: 'E-lem', text: 'middag' }, { id: '1', type: 'E-eks', text: 'spise middag' }]] }), { status: 200 });
  };
  const r: any = await checkLexinLive('spise middag', 'spise middag', null);
  assert.equal(r.quality, 'error');
});

test('Lexin: both dictionaries answered without a match -> not_found (unchanged)', async () => {
  route = () => new Response('[]', { status: 200 });
  const r: any = await checkLexinLive('glimt', 'glimt', 'noun');
  assert.equal(r.quality, 'not_found');
});

test('Wiktionary: one domain HTTP 500, the other "no such page" -> check incomplete', async () => {
  route = (url) => new Response('', { status: url.includes('no.wiktionary') ? 500 : 404 });
  const r: any = await checkWiktionaryLive('glimt', 'glimt', 'noun');
  assert.equal(r.quality, 'not_checked'); assert.equal(r.raw_preview.check_incomplete, true);
  assert.equal(normalizeSourceLookupResult(r).status, 'failed');
});

test('Wiktionary: both domains "no such page" -> not_found (unchanged)', async () => {
  route = () => new Response('', { status: 404 });
  const r: any = await checkWiktionaryLive('glimt', 'glimt', 'noun');
  assert.equal(r.quality, 'not_found');
});

test('NAOB expression: a search page HTTP 500, the rest empty -> check incomplete, not "not found"', async () => {
  let n = 0;
  route = (url) => (url.includes('s%C3%B8k') && n++ === 0) ? new Response('', { status: 500 }) : new Response('', { status: 404 });
  const r: any = await checkNAOBLive('gå i stå', 'gå i stå', null);
  assert.equal(r.quality, 'not_checked'); assert.equal(r.raw_preview.check_incomplete, true);
  assert.equal(normalizeSourceLookupResult(r).status, 'failed');
});

test('NAOB expression: every page "no such page" -> the complete answer is kept (not turned incomplete)', async () => {
  route = () => new Response('', { status: 404 });
  const r: any = await checkNAOBLive('gå i stå', 'gå i stå', null);
  assert.notEqual(r.raw_preview?.incomplete_reason, 'naob_page_failed');
});
