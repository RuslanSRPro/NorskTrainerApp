// C-1218-53 (stage 1, B1-B5): "is there a translation" - the worker counts STORED rows, the card shows only rows of its sense.
// Regression scenarios written before the fix: GAP = failed on the code of 30ed511, passes with C-1218-55; kept = worked and stays.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test <this file>
import { test } from 'node:test';
import assert from 'node:assert/strict';
const W = await import('../ai-enrichment-worker/index.ts');
const G = await import('../ai-enrichment-worker/pos-sense-guard.ts');

// tables in memory; every read the function makes must be known here (an unknown filter is an error, never "all rows")
// shown: the ids of the rows the card shows (the display, private.d10_card_display_rows_v1); the fix reads them through a public
// reader - its name is not decided, the fake answers 'd10_card_shown_rows_v1'. The code of 30ed511 never asks.
function fake(rows: { entity_translations?: any[]; entity_examples?: any[] }, shown: string[] = [], failRead = false, states: any[] = [], failShown = false) {
  const reads: string[] = [], deleted: string[] = [];
  const from = (table: string) => {
    const tests: Array<(r: any) => boolean> = []; let lo = 0, hi = Infinity, remove = false;
    const b: any = {
      delete: () => { remove = true; return b; },
      select: () => b, order: () => b, range: (a: number, z: number) => { lo = a; hi = z; return b; },
      or: (f: string) => { const parts = f.split(',').map((x) => x.split('.eq.')); tests.push((r) => parts.some(([c, v]) => String(r[c]) === v)); return b; },
      in: (c: string, v: any[]) => { tests.push((r) => v.includes(r[c])); return b; },
      eq: (c: string, v: any) => { tests.push((r) => r[c] === v); return b; },
      then: (ok: any, no: any) => Promise.resolve().then(() => { reads.push(table);
        if (failRead) return { data: null, error: { message: 'boom' } };
        const all = ((rows as any)[table] ?? []).filter((r: any) => tests.every((t) => t(r)));
        if (remove) { deleted.push(...all.map((r: any) => r.id)); (rows as any)[table] = (rows as any)[table].filter((r: any) => !all.includes(r)); return { data: null, error: null }; }
        return { data: all.slice(lo, hi + 1), error: null }; }).then(ok, no),
    };
    return b;
  };
  return { reads, deleted, rows, client: { from, rpc: async (fn: string) => { reads.push('rpc:' + fn);
    if (fn === 'd10_card_example_state_v1') return { data: states, error: null };
    if (fn === 'd10_card_shown_rows_v1') { if (failShown) return { data: null, error: { message: 'statement timeout' } };
      const on = ((rows.entity_translations ?? []) as any[]).filter((r) => shown.includes(r.id));
      return { data: on.map((r) => ({ translation_id: r.id, language_code: r.language_code, source: r.source,
        display_rank: on.filter((o) => o.language_code === r.language_code).indexOf(r) + 1 })), error: null }; }   // positions per language
    throw new Error('unexpected rpc ' + fn); } } as any };
}
const CARD = 'card-1', EXPR = 'expr-1';
// an AI row with evidence current under today's rules (hasCurrentAiEvidence)
const currentAi = (lang: 'uk' | 'en', value: string, extra: any = {}) => ({ id: `ai-${lang}`, lexeme_id: CARD, language_code: lang, translation: value,
  translation_type: 'primary', source: 'ai_fallback', translation_rank: 1, ...extra,
  enrichment_evidence: { version: G.QUALITY_VERSION, status: 'ai_reviewed', review: { status: 'accepted', version: G.QUALITY_VERSION,
    policy_version: G.REVIEW_POLICY_VERSION, approved_proposal: { missing: [lang === 'uk' ? 'translation_ua' : 'translation_en'],
      answer: { [lang === 'uk' ? 'translation_ua' : 'translation_en']: [value] } } } } });
const lexinEn = (entry: number, value: string, extra: any = {}) => ({ id: `lx-en-${entry}`, lexeme_id: CARD, language_code: 'en', translation: value,
  translation_type: 'primary', source: 'lexin', source_entry_id: entry, translation_rank: 1, enrichment_evidence: null, ...extra });
const word = (o: any = {}) => ({ kind: 'lexeme', id: CARD, lexemeId: CARD, jobId: null, ...o });

test('kept: a shown Lexin English counts as present and is the hint', async () => {
  const f = fake({ entity_translations: [currentAi('uk', 'худоба'), lexinEn(1, 'cattle')] }, ['ai-uk', 'lx-en-1']);
  const r = await W.checkCandidateMissing(f.client, word() as any);
  assert.ok(!r.missing.includes('translation_en')); assert.equal(r.existingEnglishTranslation, 'cattle');
});

test('GAP B1 krøtter: the only English is a Lexin entry of another sense (hidden on the card) -> English is missing', async () => {
  // the card: AI Ukrainian of the selected sense, Lexin English of an entry the binding did not accept (C-1216-05 hides it)
  const f = fake({ entity_translations: [currentAi('uk', 'худоба'), lexinEn(31079, 'cattle')] }, ['ai-uk']);
  const r = await W.checkCandidateMissing(f.client, word() as any);
  assert.ok(r.missing.includes('translation_en'), `missing=${JSON.stringify(r.missing)}: the hidden English is counted as present`);
});

test('GAP B3: a hidden English of another sense is no hint for the Ukrainian', async () => {
  const f = fake({ entity_translations: [lexinEn(31079, 'cattle')] }, []);
  const r = await W.checkCandidateMissing(f.client, word() as any);
  assert.equal(r.existingEnglishTranslation, null, `hint=${r.existingEnglishTranslation}`);
});

test('GAP B5: a hidden dictionary English does not exempt the AI English from review', async () => {
  const f = fake({ entity_translations: [currentAi('uk', 'худоба'), currentAi('en', 'livestock'), lexinEn(31079, 'cattle')] }, ['ai-uk']);
  const r = await W.checkCandidateMissing(f.client, word() as any);
  assert.ok(r.needsReview.includes('translation_en'), `needsReview=${JSON.stringify(r.needsReview)}`);
});

const expr = (o: any = {}) => ({ kind: 'expression', id: EXPR, lexemeId: 'expr-card', jobId: null, revalidateAi: true, selectedContext: '{}', ...o });
const exRow = (r: any) => ({ ...r, lexeme_id: null, expression_id: EXPR, translation_type: 'expression_primary' });

test('kept: expression - a shown Lexin English covers the AI English (removed)', async () => {
  const f = fake({ entity_translations: [exRow(lexinEn(5, 'contradict')), exRow({ ...currentAi('en', 'object'), id: 'ai-en' })] }, ['lx-en-5']);
  const r = await W.checkCandidateMissing(f.client, expr() as any);
  assert.deepEqual(r.aiCoveredByLexin, ['en']);
});

test('GAP B4: expression - a Lexin English of another sense does not remove the AI English', async () => {
  // the display hides the entry (binding); the worker sees the stored row only
  const f = fake({ entity_translations: [exRow(lexinEn(31079, 'cattle')), exRow({ ...currentAi('en', 'livestock'), id: 'ai-en' })] }, []);
  const r = await W.checkCandidateMissing(f.client, expr() as any);
  assert.deepEqual(r.aiCoveredByLexin, [], `aiCoveredByLexin=${JSON.stringify(r.aiCoveredByLexin)}`);
});

test('GAP (scenario 18): a Lexin English of the first sense does not remove an AI English of a second own sense', async () => {
  const f = fake({ entity_translations: [exRow(lexinEn(5, 'contradict')), exRow({ ...currentAi('en', 'object', { enrichment_evidence: undefined }), id: 'ai-en-2',
    enrichment_evidence: { ...currentAi('en', 'object').enrichment_evidence, sense_ref: 'naob:2' } })] }, ['lx-en-5']);
  const r = await W.checkCandidateMissing(f.client, expr() as any);
  assert.deepEqual(r.aiCoveredByLexin, [], `aiCoveredByLexin=${JSON.stringify(r.aiCoveredByLexin)}`);
});

test('kept (scenario 12): full audit - an old AI translation without current evidence is asked again even if shown', async () => {
  const old = { ...currentAi('uk', 'худоба'), enrichment_evidence: { version: 'old' } };
  const f = fake({ entity_translations: [old, lexinEn(1, 'cattle')] }, ['ai-uk', 'lx-en-1']);
  const r = await W.checkCandidateMissing(f.client, word({ revalidateAi: true }) as any);
  assert.ok(r.missing.includes('translation_ua'));
});

test('kept: a read failure is a technical error, nothing is decided', async () => {
  const f = fake({}, [], true);
  await assert.rejects(() => W.checkCandidateMissing(f.client, word() as any), /TRANSLATION_READ_FAILED/);
});

test('new: the shown rows cannot be read (the translations can) -> technical, nothing missing, nothing removed', async () => {
  const f = fake({ entity_translations: [currentAi('uk', 'худоба'), lexinEn(31079, 'cattle')] }, ['ai-uk'], false, [], true);
  await assert.rejects(() => W.checkCandidateMissing(f.client, word() as any), /SHOWN_ROWS_READ_FAILED/);
  assert.deepEqual(f.deleted, []);
});

test('GAP (scenario 18, removal): Lexin of the first sense shown; the AI English without a sense goes, the AI English of a second own sense stays', async () => {
  const second = exRow({ ...currentAi('en', 'object'), id: 'ai-en-2' }); second.enrichment_evidence = { ...second.enrichment_evidence, sense_ref: 'naob:2' };
  const first = exRow({ ...currentAi('en', 'contradict'), id: 'ai-en-1' });
  const f = fake({ entity_translations: [exRow(lexinEn(5, 'contradict')), first, second] }, ['lx-en-5']);
  const r: any = await W.checkCandidateMissing(f.client, expr() as any);
  const err = await W.dropAiTranslationsCoveredByLexin(f.client, expr() as any, r.aiCoveredIds ?? []);
  assert.equal(err, null);
  assert.deepEqual(f.deleted, ['ai-en-1']);
  assert.deepEqual((f.rows.entity_translations as any[]).map((t) => t.id).sort(), ['ai-en-2', 'lx-en-5']);
});
