// C-1207-12 (decided 08.12.2026): AI_BASIS_LOST by the IDENTITY of the basis of the old selected sense, not by «any own
// explanation today». Renumbering of the same article and a confirmed transfer of the binding are allowed; a new wording
// is not a loss; another article / source or an unestablished continuity is AI_BASIS_LOST (the old data kept).
// Run: node --experimental-transform-types --test supabase/functions/tests/c1207-12-basis-identity.test.mts
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { expressionContext } from '../ai-enrichment-worker/expression-quality.ts';
import { basisContinuity, basisIdentityKey, basisLostOf, retireReasonOf } from '../ai-enrichment-worker/retire-policy.ts';

const gloss = (slug: string, anchor: string | null, text: string, label: string | null = null) => ({ naob_slug: slug,
  anchor_id: anchor, expression_lemma: 'fare feil', gloss_type: 'direct', gloss_text: text, context_label: label });
const naobRow = (glosses: unknown[], extra: Record<string, unknown> = {}) => ({ id: '7a1081ef-f2fd-4ac1-b409-bb8d4312d319',
  lemma: 'fare feil', verification_evidence: { NAOB: { status: 'done', whole_unit_match: true, registered_entry: false } },
  raw_sources: { source: 'NAOB', source_type: 'uttrykk', glosses: [] }, naob_reference_glosses: glosses, ...extra });
const ctx = (glosses: unknown[]) => expressionContext(naobRow(glosses));
const evidenceOf = (context: string, senseRefs?: string[]) => ({ review: { approved_proposal: { context: JSON.parse(context),
  answer: senseRefs ? { sense_refs: senseRefs } : {} } } });
const TEXT = 'komme på avveie (i religiøs henseende); avvike fra den rette tro; jf. fare vill';
const old = ctx([gloss('fare_1', '58063553', TEXT)]);

test('identity keys: NAOB node, Ordbøkene article, Lexin / Wiktionary entry; never the text', () => {
  assert.equal(basisIdentityKey({ provider: 'NAOB', slug: 'fare_2', anchor_id: '58063553' }), 'naob#58063553');
  assert.equal(basisIdentityKey({ provider: 'NAOB', slug: 'fare_2', anchor_id: null }), 'naob-slug#fare_2');
  assert.equal(basisIdentityKey({ provider: 'Ordbokene', dictionary: 'bm', article_id: '105467', position: 2 }), 'ordbokene:bm#105467');
  assert.equal(basisIdentityKey({ provider: 'Lexin', kind: 'idiom', parent_entry_id: '12', idiom_text: 'Fare  feil', gloss: 'x' }), 'lexin-idiom#12|fare feil');
  assert.equal(basisIdentityKey({ provider: 'Wiktionary', kind: 'entry', entry_id: 'w1', sense_no: 3 }), 'wiktionary#w1');
  assert.equal(basisIdentityKey({ provider: 'NAOB', relation: 'synonym' }), null);
});

test('fare feil: the article renumbered (fare_1 -> fare_2), the same NAOB node -> continuity, not lost', () => {
  const r = basisContinuity(evidenceOf(old), ctx([gloss('fare_2', '58063553', TEXT)]));
  assert.deepEqual([r.lost, r.old], [false, ['naob#58063553']]);
});

test('a new wording of the same explanation is not a loss', () => {
  assert.equal(basisContinuity(evidenceOf(old), ctx([gloss('fare_2', '58063553', 'komme på avveie; avvike fra den rette tro')])).lost, false);
});

test('another NAOB article / node in its place -> AI_BASIS_LOST other_source, the old content is not retired', () => {
  const today = ctx([gloss('fare_1', '99990001', 'bevege seg fort; reise')]);
  const r = basisContinuity(evidenceOf(old), today);
  assert.deepEqual([r.lost, r.reason], [true, 'other_source']);
  const candidate = { kind: 'expression', selectedContext: today, g7Old: { rows: [{ evidence: evidenceOf(old) }], code: 'AI_POS_SENSE_REVIEW_REJECTED' },
    qualityDiagnostic: { sense_diagnostic: { refusal: { code: 'NOT_A_FIXED_EXPRESSION' } } } };
  assert.equal(retireReasonOf(candidate, 'AI_POS_SENSE_REVIEW_REJECTED'), null);
});

test('without a NAOB node only the same slug proves the identity', () => {
  const noAnchor = ctx([gloss('fare_1', null, TEXT)]);
  assert.equal(basisContinuity(evidenceOf(noAnchor), ctx([gloss('fare_1', null, TEXT)])).lost, false);
  assert.equal(basisContinuity(evidenceOf(noAnchor), ctx([gloss('fare_2', null, TEXT)])).reason, 'other_source');
});

test('Ordbøkene: the same article with a new text keeps the basis; another article loses it', () => {
  const ob = (article: string, text: string) => JSON.stringify({ basis: 'expression', definitions: [text],
    sources: [{ provider: 'Ordbokene', dictionary: 'bm', article_id: article }] });
  assert.equal(basisContinuity(evidenceOf(ob('105467', 'bøyning med vokalskifte')), ob('105467', 'bøyning med omlyd')).lost, false);
  assert.equal(basisContinuity(evidenceOf(ob('105467', 'bøyning med vokalskifte')), ob('105468', 'bøyning med vokalskifte')).reason, 'other_source');
});

test('the old selected sense decides: its node gone while another sense of the expression stays -> lost', () => {
  const two = ctx([gloss('fare_1', '58063553', TEXT), gloss('fare_1', '58063554', 'gå seg vill', 'overført')]);
  const refs = JSON.parse(two).senses.map((s: any) => s.ref);
  // the old answer rendered sense 1 (node 58063553); today only node 58063554 is left
  const r = basisContinuity(evidenceOf(two, [refs[0]]), ctx([gloss('fare_2', '58063554', 'gå seg vill', 'overført')]));
  assert.deepEqual([r.lost, r.reason], [true, 'other_source']);
  // it rendered sense 2: that node is still there under the new number -> not lost
  assert.equal(basisContinuity(evidenceOf(two, [refs[1]]), ctx([gloss('fare_2', '58063554', 'gå seg vill', 'overført')])).lost, false);
});

test('the old source present as a hint of another dictionary = continuity; the review judges against today\'s basis', () => {
  const today = JSON.stringify({ basis: 'expression', definitions: ['ta feil retning'],
    sources: [{ provider: 'Ordbokene', dictionary: 'bm', article_id: '777' }],
    hint_definitions: [{ provider: 'NAOB', definition: TEXT, address: { provider: 'NAOB', slug: 'fare_2', anchor_id: '58063553' } }] });
  assert.equal(basisContinuity(evidenceOf(old), today).lost, false);
  const without = JSON.stringify({ ...JSON.parse(today), hint_definitions: [] });
  assert.equal(basisContinuity(evidenceOf(old), without).reason, 'other_source');
});

test('an old basis without a recorded identity, or a selected sense the old context does not name -> unestablished', () => {
  const legacy = { review: { approved_proposal: { context: { basis: 'expression', definitions: [TEXT] }, answer: {} } } };
  assert.equal(basisContinuity(legacy, ctx([gloss('fare_2', '58063553', TEXT)])).reason, 'basis_unaddressed');
  const two = ctx([gloss('fare_1', '58063553', TEXT), gloss('fare_1', '58063554', 'gå seg vill', 'overført')]);
  assert.equal(basisContinuity(evidenceOf(two, ['naob:fare_1:deadbeef']), two).reason, 'basis_unaddressed');
});

test('a hint alone today is no basis -> no_basis_today (a foreign hint does not hide the loss)', () => {
  const hintOnly = JSON.stringify({ basis: 'expression', definitions: [], no_definition: true,
    hint_definitions: [{ provider: 'NAOB', definition: TEXT, address: { provider: 'NAOB', slug: 'fare_2', anchor_id: '58063553' } }] });
  assert.equal(basisContinuity(evidenceOf(old), hintOnly).reason, 'no_basis_today');
});

test('old content that never had a basis and word contexts keep their earlier rules', () => {
  assert.equal(basisContinuity({}, ctx([])).lost, false);
  const word = (article: string) => JSON.stringify({ article_id: article, definitions: ['x'], senses: [{ sense_id: '1', definition: 'x' }] });
  assert.equal(basisLostOf({ selectedContext: word('2') }, [{ evidence: { review: { approved_proposal: { context: JSON.parse(word('1')) } } } }]), false);
  assert.equal(basisLostOf({ selectedContext: JSON.stringify({ article_id: '2', definitions: [] }) },
    [{ evidence: { review: { approved_proposal: { context: JSON.parse(word('1')) } } } }]), true);
});
