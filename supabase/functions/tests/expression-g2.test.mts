// C-1117-02: G2 end to end - two own senses of an expression -> two references -> code check -> review binding ->
// translation rows with their sense addresses (the publish function v4 is tested on the database separately).
//   node --experimental-strip-types --test supabase/functions/tests/expression-g2.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { expressionContext, expressionTranslationsPayload, expressionOneLanguagePayload, sourceConfirmed } from '../ai-enrichment-worker/expression-quality.ts';
import { QUALITY_VERSION, sourceSenseError } from '../ai-enrichment-worker/pos-sense-guard.ts';

const idiom = (gloss: string, position: number) => ({ source: 'Lexin', kind: 'idiom', entry_id: '5356', sense_id: null,
  lemma: 'ta vare på', definition: gloss, examples: [], address: { parent_entry_id: '5356', idiom_text: 'ta vare på', gloss, position } });
const row = (lexin: any, wikt?: any) => ({ id: 'ex-1', lemma: 'ta vare på', pos: 'expression', raw_sources: {},
  verification_evidence: { Lexin: lexin, ...(wikt ? { Wiktionary: wikt } : {}) } });
// C-1117-05: the sentence of the occurrence (context.usage); C-1117-19: it no longer decides the main sense
const withUsage = (context: string) => JSON.stringify({ ...JSON.parse(context), usage: { status: 'sentence',
  sentence: 'Du må ta vare på kvitteringen.', target: 'ta vare på', token_index: 2, token_count: 3, occurrence: 't2' } });
const lexinOk = { status: 'done', found: true, usage_match: true,
  evidence: { senses: [idiom('ta hånd om, passe', 89), idiom('beholde, ikke kaste', 120)] } };

test('two own senses: stable references by address, choice required', () => {
  const c = JSON.parse(expressionContext(row(lexinOk)));
  assert.equal(c.senses.length, 2); assert.equal(c.sense_choice_required, true); assert.equal(c.no_definition, undefined);
  assert.match(c.senses[0].ref, /^lexin-idiom:5356:[0-9a-f]{8}$/);
  // the reference does not depend on the order of the idioms in the answer
  const swapped = JSON.parse(expressionContext(row({ ...lexinOk, evidence: { senses: [...lexinOk.evidence.senses].reverse() } })));
  assert.equal(swapped.senses.find((s: any) => s.definition === 'ta hånd om, passe').ref, c.senses[0].ref);
});

test('end to end: two translations, each row keeps its own sense address', () => {
  const context = withUsage(expressionContext(row(lexinOk)));
  const c = JSON.parse(context);
  const answer = { translation_ua: ['піклуватися про', 'зберігати'], translation_en: ['take care of', 'keep'],
    sense_refs: [c.senses[0].ref, c.senses[1].ref], main_sense_evidence: 'ta vare på kvitteringen' };
  const missing = ['translation_ua', 'translation_en'];
  assert.equal(sourceSenseError({ ref: 0, lemma: 'ta vare på', pos: 'expression', context, missing, answer }), null);
  const review = { version: QUALITY_VERSION, status: 'accepted', approved_proposal: { context: c, missing, answer } };
  const rows = expressionTranslationsPayload(context, review, 'ex-1', answer);
  assert.equal(rows.length, 4);
  const uk2 = rows.find((r) => r.language_code === 'uk' && r.translation_rank === 2)!;
  assert.equal(uk2.translation, 'зберігати');
  assert.equal(uk2.enrichment_evidence.sense_ref, c.senses[1].ref);
  assert.deepEqual(uk2.enrichment_evidence.sense_address,
    { provider: 'Lexin', kind: 'idiom', parent_entry_id: '5356', idiom_text: 'ta vare på', gloss: 'beholde, ikke kaste', position: 120 });
  assert.equal(rows.filter((r) => r.translation_rank === 1).every((r) => r.enrichment_evidence.sense_ref === c.senses[0].ref), true);
});

// C-1117-19: the expression's main sense is its first sense in the given order; the sentence no longer changes it
test('one translation stays the normal case: it renders the first sense, the sentence does not choose another', () => {
  const context = withUsage(expressionContext(row(lexinOk)));
  const c = JSON.parse(context);
  const missing = ['translation_ua', 'translation_en'];
  const first = { translation_ua: ['піклуватися про'], translation_en: ['take care of'], sense_refs: [c.senses[0].ref] };
  assert.equal(sourceSenseError({ ref: 0, lemma: 'ta vare på', pos: 'expression', context, missing, answer: first }), null);
  const bySentence = { translation_ua: ['зберігати'], translation_en: ['keep'], sense_refs: [c.senses[1].ref], main_sense_evidence: 'kvitteringen' };
  assert.equal(sourceSenseError({ ref: 0, lemma: 'ta vare på', pos: 'expression', context, missing, answer: bySentence }), 'AI_MAIN_SENSE_UNDETERMINED');
  const kept = JSON.stringify({ ...c, previous_main_sense: c.senses[1].ref });
  // R2 (27.11.2026): the senses are in a fixed order, so an old choice of the second one is no longer kept
  assert.equal(sourceSenseError({ ref: 0, lemma: 'ta vare på', pos: 'expression', context: kept, missing, answer: bySentence }), 'AI_MAIN_SENSE_UNDETERMINED');
  assert.equal(sourceSenseError({ ref: 0, lemma: 'ta vare på', pos: 'expression', context: kept, missing, answer: first }), null);
});

test('records of an unconfirmed check are not used', () => {
  // Lexin did not find the unit and Wiktionary answered from the English domain: no own sense, nothing confirms it
  (c => { assert.equal(c.unconfirmed_unit, true); assert.deepEqual(c.definitions, []); assert.deepEqual(c.sources, []); })(JSON.parse(expressionContext(row({ ...lexinOk, found: false, status: 'done' },
    { status: 'done', found: true, evidence: { evidence_label: 'Wiktionary (en. domain): x', senses: [] } })))); // C-1201-07: no throw - approximate path without any foreign explanation
  assert.equal(sourceConfirmed({ Wiktionary: { status: 'done', found: true, evidence: { evidence_label: 'Wiktionary (en. domain): x' } } }, 'Wiktionary'), false);
  assert.equal(sourceConfirmed({ Wiktionary: { status: 'done', found: true, evidence: { evidence_label: 'Wiktionary (no. domain): x' } } }, 'Wiktionary'), true);
});

test('a longer list is reported, not silently cut', () => {
  const many = Array.from({ length: 14 }, (_, i) => idiom(`betydning ${i + 1}`, i));
  const c = JSON.parse(expressionContext(row({ ...lexinOk, evidence: { senses: many } })));
  assert.equal(c.senses.length, 12);
  assert.deepEqual(c.senses_truncated, { offered: 12, total: 14 });
});

// C-1117-30: an expression refused for its sense / translation count keeps what the AI returned (problem list line)
import { senseRefusalDiagnostic, senseDiagnosticLine, SENSE_DIAGNOSTIC_REASONS } from '../ai-enrichment-worker/pos-sense-guard.ts';
test('expression refusal diagnostic: translation counts, named and allowed senses in one line', () => {
  const context = expressionContext(row(lexinOk));
  const c = JSON.parse(context);
  const input = { ref: 0, lemma: 'ta vare på', pos: 'expression', context, missing: ['translation_ua', 'translation_en'],
    answer: { translation_ua: ['піклуватися', 'зберігати', 'дбати'], translation_en: ['take care of'], sense_refs: [c.senses[0].ref] } };
  const reason = sourceSenseError(input)!;
  assert.equal(reason, 'AI_SINGLE_TRANSLATION_REQUIRED');
  assert.equal(SENSE_DIAGNOSTIC_REASONS.has(reason), true);
  const d = senseRefusalDiagnostic(input) as any;
  assert.deepEqual(d.translation_counts, { uk: 3, en: 1 });
  assert.equal(d.allowed_refs.length, 2);
  const line = senseDiagnosticLine(reason, d);
  assert.match(line, /^AI_SINGLE_TRANSLATION_REQUIRED: named lexin-idiom:5356:[0-9a-f]{8}; allowed /);
  assert.match(line, /uk 3 «піклуватися», «зберігати»; en 1; two allowed no/);
  assert.equal(line.includes('"') || line.includes('\\'), false);   // the problem list reads up to a quote / backslash
});

// C-1118-03: Lexin gave uk -> AI publishes en only; the rows carry the same binding and sense address
test('one language: only en rows, bound to the review and the sense', () => {
  const context = withUsage(expressionContext(row(lexinOk)));
  const c = JSON.parse(context);
  const answer = { translation_en: ['take care of'], sense_refs: [c.senses[0].ref] };
  const review = { version: QUALITY_VERSION, status: 'accepted', approved_proposal: { context: c, missing: ['translation_en'], answer } };
  const rows = expressionOneLanguagePayload(context, review, 'ex-1', 'en', answer);
  assert.equal(rows.length, 1);
  assert.deepEqual(rows.map((r) => [r.language_code, r.translation, r.translation_rank]), [['en', 'take care of', 1]]);
  assert.equal(rows[0].enrichment_evidence.sense_ref, c.senses[0].ref);
  assert.equal(rows[0].enrichment_evidence.sense_address.idiom_text, 'ta vare på');
  assert.deepEqual(expressionOneLanguagePayload(context, review, 'ex-1', 'uk', answer), []);
});
