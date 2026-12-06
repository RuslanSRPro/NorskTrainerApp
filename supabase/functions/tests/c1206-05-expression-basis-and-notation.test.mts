// C-1206-05 (decided 06.12.2026): X1 - one basis of an expression (Ordbøkene -> NAOB -> Lexin with uk -> Wiktionary ->
// Lexin without uk), the other dictionaries are hints; X2 - one reading of the notation (D70 revised), directed coverage.
// node --experimental-transform-types --test supabase/functions/tests/c1206-05-expression-basis-and-notation.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { unitSpellings, MAX_UNIT_SPELLINGS } from '../_shared/expression-variants.ts';
import { expressionContext, naobExpressionMatch, sameNaobExpression } from '../ai-enrichment-worker/expression-quality.ts';
import { twoTranslationsAllowed, secondTranslationPossible } from '../ai-enrichment-worker/pos-sense-guard.ts';

const sp = (t: string) => unitSpellings(t).spellings.sort();

// ---------------- X2 ----------------
test('X2: a separate word in parentheses gives both spellings', () => {
  assert.deepEqual(sp('gå (under) seil'), ['gå seil', 'gå under seil']);
});
test('X2: attached letters, nested, alternatives, slash only inside a several-word unit', () => {
  assert.deepEqual(sp('det er like(så) godt'), ['det er like godt', 'det er likeså godt']);
  assert.deepEqual(sp('gå (i)mellom'), ['gå imellom', 'gå mellom']);
  assert.deepEqual(sp('bli av (noe(n))'), ['bli av', 'bli av noe', 'bli av noen']);
  assert.deepEqual(sp('[være|bli] skilt'), ['bli skilt', 'være skilt']);
  assert.deepEqual(sp('kikke/se på'), ['kikke på', 'se på']);
  assert.deepEqual(sp('og/eller'), ['og/eller']);
  assert.deepEqual(sp('(ha/få) frie hender'), ['frie hender', 'få frie hender', 'ha frie hender']);
  assert.deepEqual(sp('å holde ut'), ['holde ut']);
});
test('X2: the source must cover EVERY spelling of the card (directed)', () => {
  assert.equal(sameNaobExpression('gå (under) seil', 'gå seil'), true);
  assert.equal(sameNaobExpression('gå (under) seil', 'gå under seil'), true);
  assert.equal(sameNaobExpression('gå seil', 'gå (under) seil'), false);              // no reverse expansion
  assert.equal(sameNaobExpression('gi seg god tid', '[gi|ta] seg god tid'), false);  // one of two alternatives
  assert.equal(sameNaobExpression('[gi|ta] seg god tid', 'gi seg god tid'), true);
  assert.equal(sameNaobExpression('like(så)', '[like|likeså]'), true);
  assert.equal(sameNaobExpression('holde til gode (med)', 'holde til gode (med)'), true);
  assert.equal(sameNaobExpression('holde til gode', 'holde til gode (med)'), false);
});
test('X2: an explanation in parentheses makes no false match', () => {
  // only the unit without it (the real unit) and an unattested spelling with it
  assert.equal(sameNaobExpression('(om person) være fri', 'være fri'), true);
  assert.equal(sameNaobExpression('(om person) være fri', 'være fri fra'), false);
  assert.equal(sameNaobExpression('få (av moren)', 'få'), true);
  assert.equal(sameNaobExpression('få (av moren)', 'få bank'), false);
});
test('X2: unsupported notation (comma / digits in parentheses) is reported and does not match a guess', () => {
  const u = unitSpellings('(for, til) godt år og fred');
  assert.deepEqual(u.unsupported, ['for, til']);
  assert.equal(sameNaobExpression('(for, til) godt år og fred', 'for godt år og fred'), false);
  assert.deepEqual(unitSpellings('være (1) sjef').unsupported, ['1']);
});
test('X2: more spellings than the limit -> no match with the reason', () => {
  const big = '[a|b|c] [d|e|f] [g|h|i] ord';
  const u = unitSpellings(big);
  assert.equal(u.complete, false); assert.equal(u.spellings.length, MAX_UNIT_SPELLINGS);
  assert.deepEqual(naobExpressionMatch(big, big), { match: false, reason: 'variant_limit' });
});

// ---------------- X1 ----------------
const L = 'holde ut';
const both = (obDefs: string[], naobDef: string) => ({ id: 'ex-1', lemma: L, pos: 'expression', raw_sources: {},
  verification_evidence: {
    Ordbokene: { status: 'done', whole_unit_match: true, article_id: '555' },
    NAOB: { status: 'done', whole_unit_match: true, registered_entry: true, evidence: { raw_preview: { records: [{
      registration_kind: 'meaning_headword', expression_lemma: L, slug: 'holde', anchor_id: 'a1',
      source_html_sha256: 'h', source_fetched_at: 't', definition: naobDef }] } } } },
  ordbokene_snapshot: { article_id: '555', definitions: obDefs, examples: [], snapshot: { fetched_at: 't', json_sha256: 'h' } } });

test('X1: Ordbøkene + NAOB, one explanation each -> one basis (Ordbøkene), NAOB is a hint, no second translation', () => {
  const c = JSON.parse(expressionContext(both(['tåle, klare seg'], 'vare lenge')));
  assert.equal(c.senses, undefined);                          // one sense of the basis: no sense choice
  assert.deepEqual(c.definitions, ['tåle, klare seg']);
  assert.equal(c.hint_definitions.length, 1); assert.equal(c.hint_definitions[0].provider, 'NAOB');
  assert.equal(c.sources.every((s: any) => s.provider === 'Ordbokene'), true);
  assert.ok(c.translation_constraints.some((t: string) => /hint_definitions/.test(t)));
  assert.equal(secondTranslationPossible(c), false);
});
test('X1: two senses of the basis + a hint: senses only of the basis; the hint never gives the second translation', () => {
  const c = JSON.parse(expressionContext(both(['tåle, klare seg', 'vare lenge'], 'holde stand')));
  assert.equal(c.senses.length, 2); assert.equal(c.senses.every((s: any) => s.source === 'Ordbokene'), true);
  assert.equal(twoTranslationsAllowed(c, { sense_refs: [c.senses[0].ref, c.senses[1].ref] }), true);
  assert.equal(twoTranslationsAllowed(c, { sense_refs: [c.senses[0].ref, 'naob:holde:12345678'] }), false);
  assert.equal(twoTranslationsAllowed(c, { sense_refs: [c.senses[0].ref, c.senses[0].ref] }), false);
});
test('X1: a restrictive label on the second sense of the basis: no second translation', () => {
  const c = { basis: 'expression', senses: [{ ref: 'naob:x:1' }, { ref: 'naob:x:2', usage: 'foreldet' }] };
  assert.equal(twoTranslationsAllowed(c, { sense_refs: ['naob:x:1', 'naob:x:2'] }), false);
  assert.equal(secondTranslationPossible(c), false);
});
test('X1: no Ordbøkene explanation -> NAOB is the basis (no hint)', () => {
  const row = both([], 'vare lenge');
  (row as any).ordbokene_snapshot = { article_id: '555', definitions: [], examples: [], snapshot: { fetched_at: 't', json_sha256: 'h' } };
  const c = JSON.parse(expressionContext(row));
  assert.deepEqual(c.definitions, ['vare lenge']); assert.equal(c.hint_definitions, undefined);
});

const lexinSense = (gloss: string, uk: string | null) => ({ source: 'Lexin', kind: 'entry', entry_id: '77', sense_id: `77-${gloss.length}`,
  lemma: 'ta vare på', definition: gloss, translation_uk: uk, examples: [] });
const wiktSense = (gloss: string, no: string) => ({ source: 'Wiktionary', kind: 'entry', entry_id: 'ta vare på#1', sense_id: null,
  sense_no: no, pos: 'verb', lemma: 'ta vare på', definition: gloss, examples: [] });
const own = (lexin: any[], wikt: any[]) => ({ id: 'ex-2', lemma: 'ta vare på', pos: 'expression', raw_sources: {},
  verification_evidence: {
    Lexin: { status: 'done', found: true, registered_entry: true, evidence: { senses: lexin } },
    Wiktionary: { status: 'done', found: true, registered_entry: true, evidence: { original_quality: 'registered_entry', evidence_label: 'Wiktionary (no. domain): entry', senses: wikt } } } });

test('X1: Lexin with Ukrainian -> basis Lexin, Wiktionary is a hint (no two translations across dictionaries)', () => {
  const c = JSON.parse(expressionContext(own([lexinSense('passe på', 'піклуватися')], [wiktSense('to take care of', '1')])));
  assert.equal(c.senses.length, 1); assert.equal(c.senses[0].source, 'Lexin');
  assert.equal(c.hint_definitions.length, 1); assert.equal(c.hint_definitions[0].provider, 'Wiktionary');
  assert.equal(c.sense_choice_required, undefined);
});
test('X1: Lexin without Ukrainian -> Wiktionary is the basis, Lexin the hint', () => {
  const c = JSON.parse(expressionContext(own([lexinSense('passe på', null)], [wiktSense('to take care of', '1')])));
  assert.equal(c.senses[0].source, 'Wiktionary'); assert.equal(c.hint_definitions[0].provider, 'Lexin');
});
