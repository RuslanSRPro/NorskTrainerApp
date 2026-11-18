// C-1117-17: the Lexin source check asks the Ukrainian answer WITH English (for the cache) and reads it exactly as
// the answer without English. Real answers saved 17.11.2026 (Save-LexinEngCompare_v2).
// node --experimental-strip-types --test supabase/functions/tests/lexin-check-english.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { checkLexinLive } from '../verification/adapters/lexin.ts';

const fixture = (name: string) => readFileSync(new URL(`./fixtures/lexin_eng/${name}`, import.meta.url), 'utf8');
function stubFetch(file: string, eng: '0' | '1') {
  globalThis.fetch = (async (input: any) => {
    const url = String(input?.url ?? input);
    const body = url.includes('bokm%C3%A5l-ukrainsk') ? fixture(`${file}_eng${eng}.json`) : '[]';
    return new Response(body, { status: 200 });
  }) as typeof fetch;
}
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
    stubFetch(file, '1');
    let cached: any = null;
    const after = await checkLexinLive(query, query, pos, { onUkrainianResponse: async (data) => { cached = data; } });
    assert.deepEqual(comparable(after), comparable(before));
    assert.ok(cached && Array.isArray(cached.result));
    assert.ok(cached.result.flat().some((n: any) => String(n?.type).startsWith('B-')));   // the cache keeps the English
  });
}
