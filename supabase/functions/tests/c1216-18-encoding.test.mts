// C-1216-18: both translation workers held text encoded twice (UTF-8 read as cp1251): the live prompts and the rule that
// splits a list of infinitives did not work on Ukrainian.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test <this file>
import test from 'node:test';
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { fakeTables, post } from './helpers/fake-tables.mts';

const cp1251 = new Map<string, number>();
for (let b = 128; b < 256; b++) cp1251.set(new TextDecoder('windows-1251').decode(Uint8Array.of(b)), b);
// a run of non-ASCII characters that is valid UTF-8 when written back as cp1251
function brokenRuns(text: string): string[] {
  return (text.match(/[^\x00-\x7f]{2,}/g) ?? []).filter((run) => {
    const bytes = [...run].map((c) => cp1251.get(c) ?? (c.charCodeAt(0) < 256 ? c.charCodeAt(0) : -1));
    if (bytes.includes(-1)) return false;
    try { new TextDecoder('utf-8', { fatal: true }).decode(Uint8Array.from(bytes)); return true; } catch { return false; }
  });
}
test('the detector knows broken text from good text', () => {
  assert.equal(brokenRuns('РјРѕРІР°').length, 1);
  assert.deepEqual(brokenRuns('мова, дієслово, å være på — «ікс» Разбор строки'), []);
});
test('no Edge Function holds text encoded twice (comments of three frozen nlp files excepted)', () => {
  const root = fileURLToPath(new URL('..', import.meta.url)); const found: string[] = [];
  for (const f of readdirSync(root, { recursive: true }) as string[]) {
    const p = String(f).replaceAll('\\', '/');
    if (!p.endsWith('.ts') || /^(tests|_archive)\//.test(p)) continue;
    const text = readFileSync(root + '/' + p, 'utf8').split('\n').filter((l) => !(p.startsWith('_shared/nlp/') && l.trimStart().startsWith('//'))).join('\n');
    if (brokenRuns(text).length) found.push(p);
  }
  assert.deepEqual(found, []);
});

(globalThis as any).Deno.env.get = (k: string) => ({ SUPABASE_URL: 'https://x', SUPABASE_SERVICE_ROLE_KEY: 's', GEMINI_API_KEY: 'k' } as Record<string, string>)[k];
let prompt = '', answer: unknown = [];
(globalThis as any).fetch = async (_u: unknown, init: any) => { prompt = JSON.parse(init.body).contents[0].parts[0].text;
  return new Response(JSON.stringify({ candidates: [{ content: { parts: [{ text: JSON.stringify(answer) }] } }] })); };
await import('../translation-canonicalization-worker/index.ts'); const canonicalize = (globalThis as any).__served;
await import('../translation-aspect-reorder-worker/index.ts'); const reorder = (globalThis as any).__served;
const row = (id: string, translation: string, rank: number, extra = {}) => ({ id, lexeme_id: 'L', expression_id: null, language_code: 'uk', translation, translation_type: 'primary',
  translation_rank: rank, source: 'lexin', source_entry_id: 1, sense_rank: 1, canonical_translation: null, canonicalization_metadata: null, aspect_reorder_run: null, ...extra });

test('a list of infinitives in one Lexin field is split; a phrase stays whole', async () => {
  for (const [text, want] of [['здати здавати скласти, складати', ['здати', 'здавати', 'скласти', 'складати']], ['давати пас, пасувати', ['давати пас', 'пасувати']], ['сміятися посміхатись', ['сміятися', 'посміхатись']]] as const) {
    const db = fakeTables({ entity_translations: [row('t', text, 1)], lexemes: [{ id: 'L', lemma: 'x', pos: 'verb' }] }); (globalThis as any).__fakeSupabase = db.client;
    const r = await (await canonicalize(post({ lexeme_ids: ['L'], dry_run: true }))).json();
    assert.deepEqual(r.needs_ai[0]?.candidates, want, JSON.stringify(r));
  }
});
test('the prompts reach the model in readable Ukrainian and Norwegian', async () => {
  const db = fakeTables({ entity_translations: [row('a', 'здати, здавати', 1)], lexemes: [{ id: 'L', lemma: 'x', pos: 'verb' }] }); (globalThis as any).__fakeSupabase = db.client;
  answer = [{ ref: 0, selected: 'здавати', reason: 'imperfective_preferred' }];
  await canonicalize(post({ lexeme_ids: ['L'], dry_run: false }));
  assert.deepEqual(brokenRuns(prompt), []); assert.match(prompt, /Bokmål definition/); assert.match(prompt, /prefer "досягати"/); assert.match(prompt, /"få fatt i"/);
  assert.equal(db.tables.entity_translations[0].canonical_translation, 'здавати');
  const two = fakeTables({ entity_translations: [row('a', 'здати', 1), row('b', 'здавати', 2)], lexemes: [{ id: 'L', lemma: 'x', pos: 'verb' }] }); (globalThis as any).__fakeSupabase = two.client;
  answer = [{ ref: 0, ordered_variants: ['здавати'], is_synonym_cluster: false, reasoning: 'r' }];
  await reorder(post({ lexemeIds: ['L'], dryRun: false }));
  assert.deepEqual(brokenRuns(prompt), []); assert.match(prompt, /базова недоконана форма "працювати"/);
  assert.deepEqual(two.tables.entity_translations.map((t) => [t.translation, t.translation_rank]), [['здати', 2], ['здавати', 1]]);
  assert.match(two.tables.entity_translations[0].aspect_reorder_note, /Примітка: AI виключив/);
});
