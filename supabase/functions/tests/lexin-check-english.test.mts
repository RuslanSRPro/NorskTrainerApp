// C-1117-17: the Lexin source check asks the Ukrainian answer WITH English (for the cache) and reads it exactly as
// the answer without English. Real answers saved 17.11.2026 (Save-LexinEngCompare_v2).
// node --experimental-strip-types --test supabase/functions/tests/lexin-check-english.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
const fixture = (name: string) => readFileSync(new URL(`./fixtures/lexin_eng/${name}`, import.meta.url), 'utf8');
// C-1217-15: source-request.ts takes globalThis.fetch when it is loaded. The stub was set after the import, so this test asked the
// real Lexin (or nothing, without a network) and never read its saved answers. It is set before the import now and counts its use.
let current = '', asked = 0;
const stubFetch = (file: string, eng: '0' | '1') => { current = `${file}_eng${eng}.json`; asked = 0; };
globalThis.fetch = (async (input: any) => {
  if (!String(input?.url ?? input).includes('bokm%C3%A5l-ukrainsk')) return new Response('[]', { status: 200 });
  asked++; return new Response(fixture(current), { status: 200 });
}) as typeof fetch;
const { checkLexinLive } = await import('../verification/adapters/lexin.ts');
// the node order of a Lexin answer differs between two requests (with or without English alike), so the senses
// are compared as a set (their order follows the node order today - noted for the main-sense package)
const comparable = (r: any) => {
  const { raw_preview, urls, senses, ...rest } = r ?? {};
  const key = (s: any) => `${s.entry_id}|${s.kind}|${s.lemma}|${s.definition}`;
  return { ...rest, senses: [...(senses ?? [])].sort((a, b) => key(a).localeCompare(key(b))) };
};

for (const [file, query, pos] of [['ta', 'ta', 'verb'], ['vare', 'vare', 'noun'], ['ta_vare_paa', 'ta vare på', null]] as const) {
  test(`${query}: the answer with English is read like the answer without it, and the full one goes to the cache`, async () => {
    stubFetch(file, '0');
    const before = await checkLexinLive(query, query, pos);
    assert.deepEqual([asked, before.found, (before as any).senses?.length > 0], [1, true, true], 'the saved answer is really read');
    stubFetch(file, '1');
    let cached: any = null;
    const after = await checkLexinLive(query, query, pos, { onUkrainianResponse: async (data) => { cached = data; } });
    assert.equal(asked, 1);
    assert.deepEqual(comparable(after), comparable(before));
    assert.ok(cached && Array.isArray(cached.result));
    assert.ok(cached.result.flat().some((n: any) => String(n?.type).startsWith('B-')));   // the cache keeps the English
  });
}
