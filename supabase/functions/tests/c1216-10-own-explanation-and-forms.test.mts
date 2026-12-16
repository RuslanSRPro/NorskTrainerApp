// C-1216-10: what reaches the generator and the reviewers: the own explanation only (no «jf. X»), and the full paradigm.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test <this file>
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { naobOwnText } from '../_shared/naob-own-text.ts';
const Q = await import('../ai-enrichment-worker/expression-quality.ts');
const R = await import('../ai-enrichment-worker/retire-policy.ts');
const S = await import('../ai-enrichment-worker/example-source-context.ts');
const H = await import('../ai-enrichment-worker/homograph-scope.ts');

test('the cross-references go, the meaning stays (texts of the database)', () => {
  for (const [from, to] of [
    ['gjøre (allment, offentlig) kjent; jf. bringe for dagens lys', 'gjøre (allment, offentlig) kjent'], ['jf. kurs', ''], ['[sjelden] jf. kurs', ''],
    ['lage voks- eller talglys; jf. dyppe lys ; se dyppe', 'lage voks- eller talglys'], ['iaktta; betrakte; se på', 'iaktta; betrakte; se på'],
    ['være virkningsfull; ha heldig virkning; se godt ut; gjøre seg', 'være virkningsfull; ha heldig virkning; se godt ut; gjøre seg'],
    ['ta på (seg, noen) plagg; jf. utkledd ; jf. også forkle', 'ta på (seg, noen) plagg'], ['irettesette (noen); refse (noen; jf. tilrettevise', 'irettesette (noen); refse (noen'],
    ['sømflytting, skjøter e.l. (jf. inn )', 'sømflytting, skjøter e.l.'], ['gi konsert (ved å la hatten gå rundt; jf. spille for døra)', 'gi konsert (ved å la hatten gå rundt)'],
    ['stagvende; til forskjell fra vende for vinden , jf. for', 'stagvende; til forskjell fra vende for vinden'], ['verdinedgang; motsatt lang posisjon ; se også shorte , shortsalg', 'verdinedgang; motsatt lang posisjon'],
    ['det å oppholde seg; opphold; | jf. husvære , velvære', 'det å oppholde seg; opphold'], ['avholde seg, dy seg', 'avholde seg, dy seg'], ['jfr er en forkortelse', 'jfr er en forkortelse'], [null, '']] as const)
    assert.equal(naobOwnText(from), to, String(from));
});

const row = (glosses: any[], extra: any = {}) => ({ id: 'e1', lemma: 'trekke frem i lyset', pos: 'expression', verification_evidence: { NAOB: { status: 'done', whole_unit_match: true, registered_entry: true, found: true } },
  raw_sources: { source: 'NAOB', source_type: 'uttrykk', glosses: glosses.map((gloss, i) => ({ slug: 'lys_1', type: 'direct', anchor_id: String(i + 1), naob_form: 'trekke frem i lyset', context: null, gloss })) }, ...extra });

test('an expression: the reference is in no field of the context; the address of a sense does not change', () => {
  const c = JSON.parse(Q.expressionContext(row(['gjøre kjent; jf. bringe for dagens lys'])));
  assert.deepEqual(c.definitions, ['gjøre kjent']); assert.ok(!/jf\.|dagens lys/.test(JSON.stringify(c)));
  const two = JSON.parse(Q.expressionContext(row(['gjøre kjent; jf. bringe for dagens lys', 'hente opp; jf. hente'])));
  assert.deepEqual(two.senses.map((s: any) => s.definition), ['gjøre kjent', 'hente opp']);
  assert.deepEqual(two.senses.map((s: any) => s.ref), [`naob:lys_1:${Q.addressCode('gjøre kjent; jf. bringe for dagens lys')}`, `naob:lys_1:${Q.addressCode('hente opp; jf. hente')}`], 'saved sense_ref values stay valid');
});

test('«jf. kurs» alone is no explanation: not a definition, and the other articles are read', () => {
  const r = row(['jf. kurs']); assert.equal(Q.needsNaobReferenceGlosses(r), true);
  const c = JSON.parse(Q.expressionContext(r)); assert.deepEqual(c.definitions, []); assert.equal(c.no_definition, true); assert.ok(!/kurs/.test(JSON.stringify(c)));
  const found = JSON.parse(Q.expressionContext({ ...r, naob_reference_glosses: [{ naob_slug: 'x', anchor_id: '9', expression_lemma: 'trekke frem i lyset', gloss_type: 'direct', gloss_text: 'gjøre kjent; jf. lys' }] }));
  assert.deepEqual(found.definitions, ['gjøre kjent']);
});

test('a synonym hint and the bound article of a word are cleaned as well', () => {
  const c = Q.expressionContext(row([], { naob_synonym_roots: [{ lemma: 'meddele', pos: 'verb', gloss: 'underrette; jf. melde' }] })); assert.ok(c.includes('underrette')); assert.ok(!c.includes('melde'));
  assert.equal(H.boundNaobSource({ slug: 'vente_1', definition: 'forventning; formodning; | jf. også sammensetningen påvente' }, 'vente', 'noun'), 'NAOB vente_1 (vente, noun): forventning; formodning');
  assert.throws(() => H.boundNaobSource({ slug: 'x_1', definition: 'jf. kurs' }, 'x', 'noun'), /WITHOUT_DEFINITION/);
});

test('an approval made with the reference in the text has the same basis today', () => {
  assert.equal(R.comparableExplanation('gjøre kjent; jf. bringe for dagens lys'), R.comparableExplanation('gjøre kjent'));
  assert.notEqual(R.comparableExplanation('gjøre kjent; jf. lys'), R.comparableExplanation('gjøre ukjent'));
});

// ---------------------------------------------------------------- the forms
const verb = (root: string, forms: Record<string, string[]>, lemma = 'beherske') => Object.entries(forms).map(([form_key, primary_values]) => ({ expression_id: 'e1', root_lexeme_id: root, lemma, pos: 'verb', article_id: 5006, form_key, primary_values, alternative_values: [] }));
const full = { infinitive: ['beherske'], present: ['behersker'], preterite: ['behersket', 'beherska'], past_participle: ['behersket'], imperative: ['behersk'] };
const naob: any = { status: 'available', source: 'NAOB', url: 'https://naob.no/ordbok/beherske', lemma: 'beherske', pos: 'verb', complete: false,
  forms: [{ value: 'beherske', form_key: 'infinitive' }, { value: 'behersket', form_key: 'past' }, { value: 'behersket', form_key: 'past_participle' }] };

test('beherske markedet: the paradigm of the root card completes the irregular forms of NAOB', () => {
  const m: any = S.completedMorphology(naob, S.componentMorphology('beherske markedet', verb('r', full)));
  assert.ok(m.forms.some((f: any) => f.value === 'behersker' && f.form_key === 'present')); assert.equal(m.complete, true); assert.equal(m.completed_from.source, 'NAOB');
  const old: any = S.completedMorphology({ ...naob, forms: [...naob.forms, { value: 'beherskede', form_key: 'past' }] }, S.componentMorphology('beherske markedet', verb('r', full)));
  assert.ok(old.forms.some((f: any) => f.value === 'beherskede'), 'a form only NAOB has is kept');
});

test('never another word: no component, another lemma or part of speech, a homonym with other inflection', () => {
  assert.equal(S.completedMorphology(naob, null), naob);
  assert.equal(S.completedMorphology(naob, { ...S.componentMorphology('beherske markedet', verb('r', full))!, pos: 'noun' }), naob);
  assert.equal(S.completedMorphology(naob, S.componentMorphology('styre markedet', verb('r', full, 'styre'))), naob);
  assert.equal(S.completedMorphology(naob, S.componentMorphology('beherske markedet', verb('r', { ...full, preterite: ['beharsk'], past_participle: ['beharsket'] }))), naob);
});

test('the whole path: the context given to the generator and the reviewer has the present tense', async () => {
  const html = '<html></html>'; const candidate: any = { id: 'e1', lemma: 'beherske markedet', pos: 'expression', selectedContext: JSON.stringify({ basis: 'expression', sources: [{ provider: 'NAOB', slug: 'beherske' }] }) };
  const client = { rpc: async () => ({ data: verb('r', full), error: null }), from: () => ({ select: () => ({ in: async () => ({ data: [{ url: 'https://naob.no/ordbok/beherske', html, fetched_at: 'x' }], error: null }), eq: () => ({ in: async () => ({ data: [], error: null }) }) }) }) };
  await S.attachExampleSourceContext(client, [{ candidate, missing: ['example'] }]);
  assert.ok(JSON.parse(candidate.selectedContext).example_morphology.forms.some((f: any) => f.value === 'behersker'));
});
