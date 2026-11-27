// R2+R8 (27.11.2026): expected main sense and what G7 does with old AI pairs.
// node --experimental-strip-types --test supabase/functions/tests/r2-main-sense-plan.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { expectedMainSense, sourceSenseError } from '../ai-enrichment-worker/pos-sense-guard.ts';
import { planKeptPairs, mainSenseRecord } from '../ai-enrichment-worker/main-sense-plan.ts';

const art = (id: string, defs: string[], extra: Record<string, unknown> = {}) => ({ dictionary: 'bm', article_id: id, lemma: 'x', pos: 'adverb',
  definitions: defs, examples: [], translation_constraints: [],
  senses: defs.map((d, i) => ({ sense_id: `${id}:${i + 1}`, sense_no: String(i + 1), definition: d, examples: [] })), ...extra });
const row = (translation: string, sense: string | null) => ({ translation, sense });
// nå (adverb): sense 1 'i dette øyeblikket'; the old pair had «тепер» first only through a sticky choice of :2
const naa = art('42000', ['på dette tidspunktet', 'brukt som oppfordring'], { previous_main_sense: '42000:2' });

test('ordered basis: the expected sense is the first ordinary sense, never the previous choice', () => {
  const e = expectedMainSense(naa);
  assert.equal(e.ref, '42000:1'); assert.equal(e.basis, 'first_ordinary_sense'); assert.equal(e.kind, 'ordered');
});
test('nå-shaped: the expected sense is the old SECOND pair, both languages bound -> reorder', () => {
  const p = planKeptPairs(naa, [row('ну', '42000:2'), row('зараз', '42000:1')], [row('well', '42000:2'), row('now', '42000:1')]);
  assert.equal(p.action, 'reorder');
  assert.deepEqual(p.uk, ['зараз', 'ну']); assert.deepEqual(p.en, ['now', 'well']); assert.deepEqual(p.senseRefs, ['42000:1', '42000:2']);
});
test('reorder needs EN bound too: an EN row in another order is matched by its sense, an EN row without one regenerates', () => {
  const ok = planKeptPairs(naa, [row('ну', '42000:2'), row('зараз', '42000:1')], [row('now', '42000:1'), row('well', '42000:2')]);
  assert.deepEqual(ok.en, ['now', 'well']);
  const bad = planKeptPairs(naa, [row('ну', '42000:2'), row('зараз', '42000:1')], [row('well', null), row('now', null)]);
  assert.equal(bad.action, 'regenerate'); assert.equal(bad.reason, 'pair_binding_unproven');
});
test('korrespondanse-shaped: the expected sense is not among the old rows -> regenerate (no mechanical :4 -> :2)', () => {
  const k = art('33000', ['brevveksling', 'samsvar', 'forbindelse']);
  const p = planKeptPairs(k, [row('листування', '33000:3')], [row('correspondence', '33000:3')]);
  assert.equal(p.action, 'regenerate'); assert.equal(p.reason, 'expected_sense_missing'); assert.deepEqual(p.uk, []);
});
test('first pair already the expected sense -> keep, unchanged', () => {
  const p = planKeptPairs(naa, [row('зараз', '42000:1')], [row('now', '42000:1')]);
  assert.equal(p.action, 'keep'); assert.deepEqual(p.uk, ['зараз']);
});
test('an old single row without a sense address is not invalidated by the format change -> keep (review decides)', () => {
  const p = planKeptPairs(naa, [row('зараз', null)], [row('now', null)]);
  assert.equal(p.action, 'keep'); assert.equal(p.reason, 'old_row_without_address');
  assert.deepEqual(p.senseRefs, ['42000:1']);   // R4: put to the review as the expected sense
});
test('ordered basis with every sense blocked -> no expected sense, a reason, no fallback to the previous choice', () => {
  const blocked = { ...naa, senses: [] , definitions: [] };
  const e = expectedMainSense(blocked);
  assert.equal(e.ref, null); assert.ok(e.reason);
  assert.equal(planKeptPairs(blocked, [row('ну', '42000:2')], [row('well', '42000:2')]).action, 'keep');
});
test('single-definition expression (the 1160): nothing to decide, kept, record without a blocking reason', () => {
  const expr = { basis: 'expression', lemma: 'ta seg sammen', definitions: ['skjerpe seg'] };
  const p = planKeptPairs(expr, [row('зібратися', null)], [row('pull oneself together', null)]);
  assert.equal(p.action, 'keep'); assert.deepEqual(p.uk, ['зібратися']);
  const r = mainSenseRecord(expr, null, 'kept');
  assert.equal(r.accepted_ref, null); assert.equal(r.g7, 'kept'); assert.ok(r.no_ref_reason);
});
test('G7 kept answer naming another sense than expected is refused; the reordered answer passes', () => {
  const ctx = JSON.stringify(naa);
  const ask = (refs: string[]) => sourceSenseError({ ref: 0, lemma: 'x', pos: 'adverb', context: ctx,
    missing: ['translation_ua', 'translation_en'], answer: { kept_translation: true, sense_refs: refs, translation_ua: ['a', 'b'], translation_en: ['c', 'd'] } } as any);
  assert.equal(ask(['42000:2', '42000:1']), 'AI_MAIN_SENSE_UNDETERMINED');
  assert.equal(ask(['42000:1', '42000:2']), null);
});
test('run twice: after a reorder (or a regeneration for the expected sense) the second run keeps the pair', () => {
  const first = planKeptPairs(naa, [row('ну', '42000:2'), row('зараз', '42000:1')], [row('well', '42000:2'), row('now', '42000:1')]);
  const rows = (t: string[]) => t.map((x, i) => row(x, first.senseRefs[i]));
  const second = planKeptPairs(naa, rows(first.uk), rows(first.en));
  assert.equal(second.action, 'keep'); assert.deepEqual(second.uk, first.uk);
  const k = art('33000', ['brevveksling', 'samsvar']);
  assert.equal(planKeptPairs(k, [row('листування', '33000:1')], [row('correspondence', '33000:1')]).action, 'keep');
});
test('unordered basis (two NAOB articles) keeps a valid previous choice; a stale one gives no expected sense', () => {
  const un = { lemma: 'y', pos: 'noun', basis_source: 'NAOB', sources: { NAOB: 'NAOB y-1 (subst): a | NAOB y-2 (subst): b' } };
  assert.equal(expectedMainSense(un).kind, 'unordered');
  assert.equal(expectedMainSense(un).reason, 'UNORDERED_NO_PREVIOUS');
  assert.equal(expectedMainSense({ ...un, previous_main_sense: 'y-2' }).ref, 'y-2');
  assert.equal(expectedMainSense({ ...un, previous_main_sense: 'zz' }).reason, 'PREVIOUS_NOT_IN_BASIS');
});
test('R8 record: expected, accepted, offered, g7 outcome', () => {
  const r: any = mainSenseRecord(naa, '42000:1', 'reordered');
  assert.equal(r.expected_ref, '42000:1'); assert.equal(r.accepted_ref, '42000:1'); assert.equal(r.g7, 'reordered');
  assert.deepEqual(r.offered_refs, ['42000:1', '42000:2']); assert.equal(r.no_ref_reason, undefined);
  assert.equal((mainSenseRecord(naa, '42000:1', null) as any).g7, 'new');
});

test('keep branch pairs EN by address too: UK [1, 2] with EN [2, 1] -> EN reordered to [1, 2] (external review 27.11)', () => {
  const p = planKeptPairs(naa, [row('зараз', '42000:1'), row('ну', '42000:2')], [row('well', '42000:2'), row('now', '42000:1')]);
  assert.equal(p.action, 'keep'); assert.deepEqual(p.uk, ['зараз', 'ну']); assert.deepEqual(p.en, ['now', 'well']);
  assert.deepEqual(p.senseRefs, ['42000:1', '42000:2']);
});
test('keep branch: EN naming other senses than UK -> not proven, new translation; EN without addresses -> as before', () => {
  assert.equal(planKeptPairs(naa, [row('зараз', '42000:1')], [row('well', '42000:2')]).action, 'regenerate');
  const old = planKeptPairs(naa, [row('зараз', '42000:1')], [row('now', null)]);
  assert.equal(old.action, 'keep'); assert.deepEqual(old.en, ['now']);
});

import { selectOldPairs } from '../ai-enrichment-worker/main-sense-plan.ts';
// C-1127 (797: 452 expressions skipped by G7): which old rows go to the review
test('old rows: bound pairs as before; unbound two rows or unequal numbers -> the rank-1 pair; no English -> null', () => {
  const r = (t: string, s: string | null) => ({ translation: t, sense: s });
  const ref = (x: any) => x.sense;
  assert.equal(selectOldPairs([r('a', null)], [r('b', null)], ref)!.rank1Only, false);                       // 1 / 1
  assert.equal(selectOldPairs([r('a', '1'), r('c', '2')], [r('b', '1'), r('d', '2')], ref)!.rank1Only, false); // bound 2 / 2
  const two = selectOldPairs([r('a', null), r('c', null)], [r('b', null), r('d', null)], ref)!;               // 447
  assert.deepEqual([two.rank1Only, two.uk.map((x) => x.translation), two.en.map((x) => x.translation)], [true, ['a'], ['b']]);
  const uneven = selectOldPairs([r('a', null)], [r('b', null), r('d', null)], ref)!;                          // uk 1 / en 2
  assert.deepEqual([uneven.rank1Only, uneven.en.map((x) => x.translation)], [true, ['b']]);
  assert.equal(selectOldPairs([r('a', null), r('c', null)], [], ref), null);                                  // 48: no English
});
test('the rank-1 pair is reviewed as the expected sense; UK and EN addressed to different senses regenerate', () => {
  const p = planKeptPairs(naa, [row('зараз', null)], [row('now', null)]);
  assert.deepEqual([p.action, p.reason, p.senseRefs], ['keep', 'old_row_without_address', ['42000:1']]);
  assert.equal(planKeptPairs(naa, [row('зараз', '42000:1')], [row('well', '42000:2')]).action, 'regenerate');
});
