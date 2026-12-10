// C-1130 (30.11.2026): G7 never offers the content of a hidden duplicate card to the main card.
// The two G7 readers are not exported (index.ts starts a server when imported), so their CURRENT source text is cut
// out of index.ts at test time and run with a recording fake client; no copy of their logic lives here.
// node --experimental-transform-types --test supabase/functions/tests/c1130-g7-no-duplicate-content.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { selectOldPairs } from '../ai-enrichment-worker/main-sense-plan.ts';
import { oldAiExamplePair } from '../ai-enrichment-worker/card-example-need.ts';
import * as dup from '../ai-enrichment-worker/duplicate-content.ts';

const source = readFileSync(new URL('../ai-enrichment-worker/index.ts', import.meta.url), 'utf8').replace(/\r\n/g, '\n');
const cut = (head: string): string => {
  const start = source.indexOf(head);
  assert.ok(start >= 0, `not found in index.ts: ${head}`);
  let depth = 0, i = source.indexOf('{', source.indexOf(')', start));
  // skip a return-type annotation that contains braces: find the body brace after the signature's closing ") ... {"
  const sigEnd = source.indexOf(' {\n', start);
  i = sigEnd + 1;
  for (let j = i; j < source.length; j++) {
    if (source[j] === '{') depth++;
    else if (source[j] === '}' && --depth === 0) return source.slice(start, j + 1);
  }
  throw new Error('unbalanced: ' + head);
};
const code = ["const AI_SOURCE = 'ai_fallback';", cut('function oldSenseRef('),
  cut('async function existingAiTranslations('), cut('async function existingAiExample(')].join('\n');
const js = stripTypeScriptTypes(code, { mode: 'transform' });
// the duplicate helpers are passed in so that a version which still calls them is caught (and not a ReferenceError)
// C-1207-19 stage B: the readers take the card's AI content from the read of its basis (card_ai_content via
// d10_basis_read_v1); the stub below answers that read from the fake tables of the client
const cardAiContent = async (db: any, c: any) => {
  const { data } = await db.rpc('d10_basis_read_v1', { p_kind: 'card_ai_content', p_args: { lexeme_id: c.id } });
  return { rows: data.rows, meta: data.meta, entry: { kind: 'card_ai_content', args: {}, fp: data.fp } };
};
const make = new Function('selectOldPairs', 'oldAiExamplePair', 'duplicateContent', 'duplicateTranslationProposal',
  'duplicateExampleProposal', 'cardAiContent', 'throwIfSourceDeferred', `${js}\nreturn { existingAiTranslations, existingAiExample };`);
const g7 = make(selectOldPairs, oldAiExamplePair, dup.duplicateContent, dup.duplicateTranslationProposal, dup.duplicateExampleProposal,
  cardAiContent, () => {});

// recording fake client: tables answer with the given rows; the duplicate RPC answers with a VALID duplicate inventory
const duplicateInventory = [{ lexeme_id: 'hidden-card', proof: { ok: true, rule: 'R1v' },
  translations: [
    { id: 't1', lexeme_id: 'hidden-card', language_code: 'uk', translation: 'чужий переклад', source: 'ai_fallback', translation_type: 'primary', translation_rank: 1 },
    { id: 't2', lexeme_id: 'hidden-card', language_code: 'en', translation: 'foreign translation', source: 'ai_fallback', translation_type: 'primary', translation_rank: 1 }],
  examples: [{ id: 'e1', updated_at: '2026-11-29T00:00:00Z', language_code: 'nb', example_text: 'et lånt eksempel', translation_uk: 'позичений приклад',
    enrichment_evidence: { highlights: { nb: ['lånt'], uk: ['позичений'] } } }] }];
const client = (rows: { entity_translations?: any[]; entity_examples?: any[] }) => {
  const calls: string[] = [];
  const query = (table: string) => {
    const q: any = { select: () => q, eq: () => q, in: () => q, limit: () => q,
      then: (ok: any) => ok({ data: (rows as any)[table] ?? [], error: null }) };
    return q;
  };
  return { calls, from: (t: string) => { calls.push(`from:${t}`); return query(t); },
    rpc: async (name: string) => {
      if (name === 'd10_basis_read_v1') {
        calls.push('read:card_ai_content');
        const tr = (rows.entity_translations ?? []).filter((r: any) => r.source === 'ai_fallback');
        const ex = (rows.entity_examples ?? []).filter((r: any) => r.source === undefined || r.source === 'ai_fallback');
        return { data: { rows: [{ translations: tr, examples: ex }], fp: 'x',
          meta: { translations: Object.fromEntries(tr.map((r: any) => [r.id, r.updated_at ?? null])),
            examples: Object.fromEntries(ex.map((r: any) => [r.id, { updated_at: r.updated_at ?? null, enrichment_evidence: r.enrichment_evidence ?? null }])) } },
          error: null };
      }
      calls.push(`rpc:${name}`); return { data: duplicateInventory, error: null }; } };
};
const card = { id: 'main-card', kind: 'lexeme' };

test('index.ts no longer imports or calls the duplicate-content helpers', () => {
  assert.ok(!/from '\.\/duplicate-content\.ts'/.test(source));
  assert.ok(!/duplicate(Content|TranslationProposal|ExampleProposal)\s*\(/.test(source));
  assert.ok(!source.includes('d10_duplicate_content_candidates_v2'));
});

test('translation: no own old pair -> null (ordinary new translation); the duplicate RPC is never asked', async () => {
  const db = client({ entity_translations: [] });
  assert.equal(await g7.existingAiTranslations(db, card), null);
  assert.ok(!db.calls.some((c) => c.startsWith('rpc:')), db.calls.join(','));
});

test('example: no own old example -> null (ordinary new example); the duplicate RPC is never asked', async () => {
  const db = client({ entity_examples: [] });
  assert.equal(await g7.existingAiExample(db, card), null);
  assert.ok(!db.calls.some((c) => c.startsWith('rpc:')), db.calls.join(','));
});

test('translation: the card OWN old pair is still offered to the G7 review, never marked as borrowed', async () => {
  const db = client({ entity_translations: [
    { id: 'o1', language_code: 'uk', translation: 'свій переклад', source: 'ai_fallback', translation_type: 'primary', translation_rank: 1 },
    { id: 'o2', language_code: 'en', translation: 'own translation', source: 'ai_fallback', translation_type: 'primary', translation_rank: 1 }] });
  const old = await g7.existingAiTranslations(db, card);
  assert.ok(old, 'own pair expected');
  assert.equal(old.borrowedFrom, undefined);
  assert.deepEqual(old.uk.map((r: any) => r.translation), ['свій переклад']);
  assert.ok(!db.calls.some((c) => c.startsWith('rpc:')));
});
