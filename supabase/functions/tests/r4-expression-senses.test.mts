// R4 (27.11.2026): Ordbokene / NAOB explanations of an expression as sense records.
// node --experimental-strip-types --test supabase/functions/tests/r4-expression-senses.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { expressionContext, expressionTranslationsPayload } from '../ai-enrichment-worker/expression-quality.ts';
import { expectedMainSense, sourceSenseError, normalizeSenseAnswer, QUALITY_VERSION } from '../ai-enrichment-worker/pos-sense-guard.ts';
import { planKeptPairs } from '../ai-enrichment-worker/main-sense-plan.ts';

const L = 'holde ut';
const ob = (defs: string[]) => ({ id: 'ex-9', lemma: L, pos: 'expression', raw_sources: {},
  verification_evidence: { Ordbokene: { status: 'done', whole_unit_match: true, article_id: '555' } },
  ordbokene_snapshot: { article_id: '555', definitions: defs, examples: [], snapshot: { fetched_at: 't', json_sha256: 'h' } } });
const naob = (glosses: Array<{ gloss: string; context?: string }>) => ({ id: 'ex-9', lemma: L, pos: 'expression',
  raw_sources: { source: 'NAOB', source_type: 'uttrykk', glosses: glosses.map((g, i) => ({ type: 'direct', naob_form: L, gloss: g.gloss,
    slug: 'holde', anchor_id: `a${i}`, context: g.context ?? null })) },
  verification_evidence: { NAOB: { status: 'done', whole_unit_match: true } } });

test('two Ordbokene explanations: two sense records, the first is the expected main sense', () => {
  const c = JSON.parse(expressionContext(ob(['tåle, klare seg', 'vare lenge'])));
  assert.equal(c.senses.length, 2); assert.equal(c.sense_choice_required, true);
  assert.match(c.senses[0].ref, /^ordbokene:555:[0-9a-f]{8}$/);
  assert.deepEqual(c.senses[1].address, { provider: 'Ordbokene', dictionary: 'bm', article_id: '555', position: 2 });
  assert.deepEqual(c.definitions, ['tåle, klare seg', 'vare lenge']);   // visible basis text unchanged
  assert.equal(expectedMainSense(c).ref, c.senses[0].ref);
});
test('references stay when the order of the explanations changes', () => {
  const a = JSON.parse(expressionContext(ob(['tåle, klare seg', 'vare lenge'])));
  const b = JSON.parse(expressionContext(ob(['vare lenge', 'tåle, klare seg'])));
  assert.equal(b.senses.find((s: any) => s.definition === 'vare lenge').ref, a.senses[1].ref);
});
test('one explanation (the 1160): the context is exactly as before - no sense records', () => {
  const c = JSON.parse(expressionContext(ob(['tåle, klare seg'])));
  assert.equal(c.senses, undefined); assert.equal(c.sense_choice_required, undefined);
  assert.equal(c.translation_constraints.length, 2);
  // the same text twice is one explanation
  assert.equal(JSON.parse(expressionContext(ob(['vare lenge', 'Vare lenge']))).senses, undefined);
});
test('NAOB: a restrictive label is not the main sense; labels kept as usage', () => {
  const c = JSON.parse(expressionContext(naob([{ gloss: 'holde stand', context: 'foreldet' }, { gloss: 'tåle' }])));
  assert.equal(c.senses.length, 2); assert.match(c.senses[0].ref, /^naob:holde:/);
  assert.equal(c.senses[0].usage, 'foreldet');
  assert.equal(expectedMainSense(c).ref, c.senses[1].ref);
});
test('a new answer without a sense is named by code; an answer naming the 2nd sense is refused', () => {
  const ctx = expressionContext(ob(['tåle, klare seg', 'vare lenge']));
  const c = JSON.parse(ctx);
  const m = ['translation_ua', 'translation_en'];
  const named = normalizeSenseAnswer(ctx, m, { translation_ua: ['витримати'], translation_en: ['endure'] });
  assert.deepEqual(named.sense_refs, [c.senses[0].ref]);
  assert.equal(sourceSenseError({ ref: 0, lemma: L, pos: 'expression', context: ctx, missing: m, answer: named } as any), null);
  assert.equal(sourceSenseError({ ref: 0, lemma: L, pos: 'expression', context: ctx, missing: m,
    answer: { translation_ua: ['тривати'], translation_en: ['last'], sense_refs: [c.senses[1].ref] } } as any), 'AI_MAIN_SENSE_UNDETERMINED');
});
test('G7: an old unaddressed translation is put to the review as the expected sense (not refused for the format)', () => {
  const ctx = expressionContext(ob(['tåle, klare seg', 'vare lenge']));
  const c = JSON.parse(ctx);
  const plan = planKeptPairs(c, [{ translation: 'витримати', sense: null }], [{ translation: 'endure', sense: null }]);
  assert.equal(plan.action, 'keep'); assert.deepEqual(plan.senseRefs, [c.senses[0].ref]);
  const m = ['translation_ua', 'translation_en'];
  const kept = { kept_translation: true, sense_refs: plan.senseRefs, translation_ua: plan.uk, translation_en: plan.en };
  assert.equal(sourceSenseError({ ref: 0, lemma: L, pos: 'expression', context: ctx, missing: m, answer: kept } as any), null);
  // without the binding the same kept answer would be refused (that is what R4 avoids)
  assert.equal(sourceSenseError({ ref: 0, lemma: L, pos: 'expression', context: ctx, missing: m,
    answer: { ...kept, sense_refs: [] } } as any), 'AI_SENSE_AMBIGUOUS');
  // second run: the written row carries the address -> kept as it is
  assert.equal(planKeptPairs(c, [{ translation: 'витримати', sense: c.senses[0].ref }], [{ translation: 'endure', sense: c.senses[0].ref }]).reason,
    'first_pair_is_expected');
});
test('the written rows carry the sense address of the explanation', () => {
  const ctx = expressionContext(ob(['tåle, klare seg', 'vare lenge']));
  const c = JSON.parse(ctx);
  const answer = { translation_ua: ['витримати'], translation_en: ['endure'], sense_refs: [c.senses[0].ref] };
  const m = ['translation_ua', 'translation_en'];
  const review = { version: QUALITY_VERSION, status: 'accepted', approved_proposal: { context: c, missing: m, answer } };
  const rows = expressionTranslationsPayload(ctx, review, 'ex-9', answer);
  assert.equal(rows.length, 2);
  assert.ok(rows.every((r) => r.enrichment_evidence.sense_ref === c.senses[0].ref && (r.enrichment_evidence as any).sense_address.position === 1));
});
