// C-1117-07: Ordbokene labels ($ + entity) are read by the concept snapshot instead of dropping the explanation.
// node --experimental-strip-types --test supabase/functions/tests/ordbokene-labels.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { articleContext, defaultMainSense, twoTranslationsAllowed, basisSenses } from '../ai-enrichment-worker/pos-sense-guard.ts';
import { ORDBOKENE_CONCEPTS, ORDBOKENE_CONCEPTS_VERSION, conceptLabel } from '../_shared/ordbokene-concepts.ts';

const fixture = (name: string) => JSON.parse(readFileSync(new URL(`./fixtures/${name}`, import.meta.url), 'utf8'));
const ctx = (article: any, id: string, lemma: string, pos: string) => JSON.parse(articleContext(article, id, lemma, pos, 'bm'));
const sense = (c: any, id: string) => c.senses.find((s: any) => s.sense_id === id);
// the explanation of lyse 36321 sense 7 that carries the label (synthetic variants change only its code)
const lyseWithLabel = (code: string) => {
  const a = fixture('ordbokene_lyse_36321.json');
  const walk = (x: any) => {
    if (Array.isArray(x)) return x.forEach(walk);
    if (!x || typeof x !== 'object' || x.type_ === 'sub_article') return;
    if (x.type_ === 'explanation' && x.items?.[0]?.id === 'overf') x.items[0].id = code;
    Object.values(x).forEach(walk);
  };
  walk(a.body.definitions);
  return ctx(a, '36321', 'lyse', 'verb');
};

test('snapshot: version and the purpose of the labels met so far', () => {
  assert.equal(ORDBOKENE_CONCEPTS_VERSION, 'bm-concepts-2026-11-17-eedc535397fb');
  assert.equal(Object.keys(ORDBOKENE_CONCEPTS).length, 424);
  assert.deepEqual(conceptLabel('overf'), { code: 'overf', text: 'i overført betydning', role: 'usage', restrictive: false });
  assert.deepEqual(conceptLabel('e_l'), { code: 'e_l', text: 'eller lignende', role: 'reading' });
  assert.deepEqual(conceptLabel('el'), { code: 'el', text: 'eller', role: 'reading' });
  assert.deepEqual(conceptLabel('jf'), { code: 'jf', text: 'jamfør', role: 'reference' });
  assert.deepEqual(conceptLabel('i_gramm'), { code: 'i_gramm', text: 'i grammatikk', role: 'grammar' });
  assert.deepEqual(conceptLabel('foreld'), { code: 'foreld', text: 'foreldet', role: 'usage', restrictive: true });
  assert.deepEqual(conceptLabel('dial'), { code: 'dial', text: 'i dialekter', role: 'usage', restrictive: true });
  assert.deepEqual(conceptLabel('sj'), { code: 'sj', text: 'sjelden', role: 'usage', restrictive: true });
  assert.deepEqual(conceptLabel('off'), { code: 'off', text: 'offentlig', role: 'unclassified' });
  assert.deepEqual(conceptLabel('zzz'), { code: 'zzz', text: 'zzz', role: 'unknown' });
});

test('lyse 36321 (verb): the figurative sense keeps its explanation; overført is a usage label, not restrictive', () => {
  const c = ctx(fixture('ordbokene_lyse_36321.json'), '36321', 'lyse', 'verb');
  assert.equal(c.ordbokene_concepts_version, ORDBOKENE_CONCEPTS_VERSION);
  assert.equal(c.ordbokene_labels_undecided, undefined);
  assert.deepEqual(c.senses.map((s: any) => [s.sense_id, s.definition]), [
    ['36321:2', 'gi fra seg lys; skinne, stråle'],
    ['36321:7', 'i overført betydning: tydelig og klart bære preg av noe; vitne om'],
    ['36321:4', 'spre lys; gjøre det lyst på et sted'],
    ['36321:5', 'kunngjøre offentlig'],
    ['36321:6', 'uttrykke ønske om noe for et annet menneske'],
  ]);
  const s7 = sense(c, '36321:7');
  assert.deepEqual(s7.labels, [{ code: 'overf', text: 'i overført betydning', role: 'usage', restrictive: false }]);
  assert.deepEqual(s7.usage, ['i overført betydning']);
  assert.equal(s7.restrictive, false);
  assert.equal(s7.undecided, false);
  for (const id of ['36321:2', '36321:4', '36321:5', '36321:6']) assert.equal(sense(c, id).labels, undefined);
  assert.ok(c.definitions.includes('i overført betydning: tydelig og klart bære preg av noe'));
  assert.deepEqual(c.see_also, ['erklære', 'tillyse']);
  // the main sense does not move; the figurative sense may be a second sense
  assert.equal(defaultMainSense(c), '36321:2');
  assert.equal(twoTranslationsAllowed(c, { sense_refs: ['36321:2', '36321:7'] }), true);
});

test('ta 59502 (verb): three explanations restored, reading and grammar labels are not usage labels', () => {
  const c = ctx(fixture('ordbokene_ta_59502.json'), '59502', 'ta', 'verb');
  // R3 (27.11.2026): + the sense defined only by a synonym (59502:27 = måle: ta mål, ta temperaturen, ta pulsen),
  // dropped before as a "see also"; 24 -> 25
  assert.equal(c.senses.length, 25);
  assert.equal(sense(c, '59502:27').definition, '= måle');
  assert.equal(c.ordbokene_labels_undecided, undefined);
  const restored: Array<[string, string, any[]]> = [
    ['59502:20', 'få i seg mat, drikke, medisin eller lignende', [{ code: 'e_l', text: 'eller lignende', role: 'reading' }]],
    ['59502:30', 'brukt i uttrykk for å mene noe eller gjøre noe for å endre en tilstand, utvikling eller lignende; utføre en bestemt handling',
      [{ code: 'e_l', text: 'eller lignende', role: 'reading' }]],
    ['59502:17', 'i grammatikk: følges av et bestemt ledd; kreve en viss form av et tilknyttet ord',
      [{ code: 'i_gramm', text: 'i grammatikk', role: 'grammar' }]],
  ];
  for (const [id, definition, labels] of restored) {
    const s = sense(c, id);
    assert.equal(s.definition, definition, id);
    assert.deepEqual(s.labels, labels, id);
    assert.deepEqual(s.usage, [], id);           // not usage labels
    assert.equal(s.restrictive, false, id);
    assert.equal(s.undecided, false, id);
  }
  assert.equal(c.senses.filter((s: any) => s.labels).length, 3);
  assert.equal(defaultMainSense(c), '59502:31');
  assert.equal(twoTranslationsAllowed(c, { sense_refs: ['59502:31', '59502:20'] }), true);
});

test('a restrictive usage label: never the default main sense, never a second translation', () => {
  const c = lyseWithLabel('foreld');
  assert.equal(sense(c, '36321:7').definition, 'foreldet: tydelig og klart bære preg av noe; vitne om');
  assert.equal(sense(c, '36321:7').restrictive, true);
  assert.equal(twoTranslationsAllowed(c, { sense_refs: ['36321:2', '36321:7'] }), false);
  assert.equal(defaultMainSense(c), '36321:2');
  // the same label on the first sense moves the default to the next ordinary one
  const first = { ...c, senses: [{ ...sense(c, '36321:7'), sense_id: '36321:1' }, ...c.senses] };
  assert.equal(defaultMainSense(first), '36321:2');
});

test('an unknown or unclassified label keeps the explanation, blocks automatic choice and is reported', () => {
  for (const [code, role] of [['zzz', 'unknown'], ['off', 'unclassified']] as const) {
    const c = lyseWithLabel(code);
    const s7 = sense(c, '36321:7');
    assert.ok(s7.definition.endsWith(': tydelig og klart bære preg av noe; vitne om'), code);
    assert.equal(s7.undecided, true, code);
    assert.deepEqual(s7.usage, [], code);
    assert.deepEqual(c.ordbokene_labels_undecided, [{ code, text: code === 'zzz' ? 'zzz' : 'offentlig', role, sense_id: '36321:7' }]);
    assert.equal(twoTranslationsAllowed(c, { sense_refs: ['36321:2', '36321:7'] }), false, code);
    assert.equal(basisSenses(c).senses.find((s) => s.ref === '36321:7')?.undecided, true, code);
  }
});

test('stråle 57818 (verb): "jf. strålende" is a see-also reference, never a meaning', () => {
  const c = ctx(fixture('ordbokene_straale_57818.json'), '57818', 'stråle', 'verb');
  assert.ok(c.see_also.includes('strålende'));
  assert.ok(!c.definitions.some((d: string) => /jamfør|strålende/.test(d)));
});
