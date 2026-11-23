// Time budget and shared NAOB quota (_shared/source-request.ts, C-1123-08). Fake network and fake quota slot.
//   node --experimental-transform-types --test supabase/functions/tests/source-budget.test.mts (parameter properties need transform)
import test from 'node:test';
import assert from 'node:assert/strict';
import { createSourceFetch, withSourceDeadline, isSourceDeferred, SourceDeferred } from '../_shared/source-request.ts';

type Call = { url: string; redirect?: string };
function fakeNet(routes: Record<string, () => Response>) {
  const calls: Call[] = [];
  const impl = (async (input: any, init: any = {}) => {
    const url = typeof input === 'string' ? input : input.url;
    calls.push({ url, redirect: init.redirect });
    const route = routes[url];
    if (!route) return new Response('missing', { status: 404 });
    return route();
  }) as typeof fetch;
  return { impl, calls };
}
const allow = async () => ({ allowed: true, retry_after_ms: 0 });
const soon = () => Date.now() + 20000;

async function deferredOf(p: Promise<unknown>): Promise<SourceDeferred> {
  try { await p; } catch (e) { if (isSourceDeferred(e)) return e; throw e; }
  throw new Error('expected SourceDeferred');
}

test('NAOB request without a quota slot is deferred (source_quota), the network is not touched', async () => {
  const net = fakeNet({ 'https://naob.no/ordbok/gå': () => new Response('<html/>') });
  const deny = async () => ({ allowed: false, retry_at: '2030-01-01T00:00:00Z' });
  const f = createSourceFetch(net.impl, deny as any);
  const d = await deferredOf(withSourceDeadline(soon(), () => f('https://naob.no/ordbok/gå')));
  assert.equal(d.reason, 'source_quota');
  assert.equal(d.retryAt, '2030-01-01T00:00:00Z');
  assert.equal(net.calls.length, 0);
});

test('every redirect hop to NAOB takes its own slot; a redirect outside NAOB is refused', async () => {
  let slots = 0;
  const count = async () => { slots++; return { allowed: true, retry_after_ms: 0 }; };
  const net = fakeNet({
    'https://naob.no/ordbok/ga': () => new Response(null, { status: 301, headers: { location: '/ordbok/g%C3%A5' } }),
    'https://naob.no/ordbok/g%C3%A5': () => new Response('<html>ok</html>'),
    'https://naob.no/away': () => new Response(null, { status: 302, headers: { location: 'https://example.com/' } }),
  });
  const f = createSourceFetch(net.impl, count as any);
  const r = await withSourceDeadline(soon(), () => f('https://naob.no/ordbok/ga'));
  assert.equal(await r.text(), '<html>ok</html>');
  assert.equal(slots, 2);
  assert.ok(net.calls.every((c) => c.redirect === 'manual'));
  await assert.rejects(withSourceDeadline(soon(), () => f('https://naob.no/away')), /NAOB_REDIRECT_OUTSIDE_SOURCE/);
});

test('NAOB 429 sets a shared cooldown (Retry-After) and defers, it is not "not found"', async () => {
  const cooldowns: number[] = [];
  const slot = async (c = 0) => { if (c) cooldowns.push(c); return { allowed: true, retry_after_ms: 0, retry_at: c ? 'later' : undefined }; };
  const net = fakeNet({ 'https://naob.no/s%C3%B8k?q=x': () => new Response('slow down', { status: 429, headers: { 'retry-after': '45' } }) });
  const f = createSourceFetch(net.impl, slot as any);
  const d = await deferredOf(withSourceDeadline(soon(), () => f('https://naob.no/s%C3%B8k?q=x')));
  assert.equal(d.reason, 'source_quota');
  assert.deepEqual(cooldowns, [45]);
});

test('too little time left: deferred as time_budget before any request', async () => {
  const net = fakeNet({ 'https://ord.uib.no/api/x': () => new Response('{}') });
  const f = createSourceFetch(net.impl, allow as any);
  const d = await deferredOf(withSourceDeadline(Date.now() + 1500, () => f('https://ord.uib.no/api/x')));
  assert.equal(d.reason, 'time_budget');
  assert.equal(net.calls.length, 0);
});

test('a deferred check saves the NAOB responses it already got; the next call replays them without the network', async () => {
  const saved: any[] = [];
  const checkpoint = { load: async () => saved.slice(), save: async (rows: any[]) => { saved.splice(0, saved.length, ...rows); } };
  const net = fakeNet({ 'https://naob.no/ordbok/a': () => new Response('A') });
  let slotsOpen = 1;
  const slot = async () => (slotsOpen-- > 0 ? { allowed: true, retry_after_ms: 0 } : { allowed: false, retry_at: 'x' });
  const f = createSourceFetch(net.impl, slot as any);
  const run = () => withSourceDeadline(soon(), async () => {
    const a = await (await f('https://naob.no/ordbok/a')).text();
    const b = await (await f('https://naob.no/ordbok/b')).text();
    return a + b;
  }, checkpoint);
  const d = await deferredOf(run());
  assert.equal(d.reason, 'source_quota');
  assert.equal(saved.length, 1);
  assert.equal(saved[0].url, 'https://naob.no/ordbok/a');
  // second call: page a comes from the checkpoint (no request, no slot), page b still waits for the quota
  const callsBefore = net.calls.length;
  await deferredOf(run());
  assert.equal(net.calls.filter((c) => c.url === 'https://naob.no/ordbok/a').length, 1);
  assert.equal(net.calls.length, callsBefore);
});

test('other sources without a deadline pass through untouched (no slot, no timeout wrapper)', async () => {
  let slots = 0;
  const net = fakeNet({ 'https://ord.uib.no/api/y': () => new Response('{"ok":1}') });
  const f = createSourceFetch(net.impl, (async () => { slots++; return { allowed: true }; }) as any);
  const r = await f('https://ord.uib.no/api/y');
  assert.equal(await r.text(), '{"ok":1}');
  assert.equal(slots, 0);
});
