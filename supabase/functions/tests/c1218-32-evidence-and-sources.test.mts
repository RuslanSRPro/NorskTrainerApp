// C-1218-32: the check of the step A experiment (C-1218-31, 18.12.2026) and the audits that followed.
// (1) a shown variant number outside the group was turned into an existing one ([-1, 1] -> [0, 1]); (2) every meaning names its
// evidence; a use without a translation in the group is «unresolved», not an empty meaning; a broken variant is excluded as broken;
// (3) svikte 12681: «переставати працювати» was split into «переставати» and «працювати»; (4) idiom texts: nested brackets, a
// placeholder in the last bracket, a missing «)» (få: «få (noe) i havn (...»); (5) the Lexin field of every row is stored.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test <this file>
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { partitionFromAnswer, partitionPrompt, partitionSchema, type PartitionCase } from '../ai-review-experiment/lexin-partition.ts';
import { partitionDecision } from '../_shared/sense-partition.ts';
import { cleanTranslationSenseGroups, cleanTranslationText } from '../_shared/lexin-translation-text.ts';
import { parseIdiomText } from '../_shared/lexin-idiom-text.ts';

const two: PartitionCase = { id: 'T', input: { lemma: 'lys', pos: 'noun', uk: ['світло', 'свічка'], en: ['light'], explanation_uk: 'джерело світла; освітлення',
  examples: [{ nb: 'slå på lyset!' }, { nb: 'levende lys' }], other_groups: [] } };
const rev = { ...two, input: { ...two.input, order: 'reverse' as const } };
const ev = (examples: number[] = [0], explanation: number[] = []) => ({ examples, explanation });
const ans = (meanings: any[], o: any = {}) => ({ meanings, unresolved: [], excluded: [], ambiguous: [], insufficient: 'none', reason: 'r', ...o });

test('(1) a shown number outside the group is an error in every place and in both orders, never mapped to an existing one', () => {
  for (const c of [two, rev]) {
    assert.match(partitionFromAnswer(c, ans([{ evidence: ev(), uk: [-1, 1], en: [] }])).protocol!, /invented Ukrainian variant -1/, 'it gave [0, 1]');
    assert.match(partitionFromAnswer(c, ans([{ evidence: ev(), uk: [-2, 0], en: [] }])).protocol!, /invented Ukrainian variant -2/);
    assert.match(partitionFromAnswer(c, ans([{ evidence: ev(), uk: [0], en: [] }], { excluded: [{ uk: -1, reason: 'unsuitable' }] })).protocol!, /invented/);
    assert.match(partitionFromAnswer(c, ans([{ evidence: ev(), uk: [0], en: [] }], { ambiguous: [-1] })).protocol!, /invented/);
    assert.match(partitionFromAnswer(c, ans([{ evidence: ev(), uk: [0, 2], en: [] }])).protocol!, /invented Ukrainian variant 2/);
  }
  assert.match(partitionFromAnswer(rev, ans([{ evidence: ev(), uk: [-1, 0], en: [] }])).protocol!, /invented/, 'reversed: it gave [0, 1]');
  const ok = partitionFromAnswer(rev, ans([{ evidence: ev([0]), uk: [1], en: [0] }, { evidence: ev([1]), uk: [0], en: [] }]));
  assert.equal(ok.protocol, null); assert.deepEqual(ok.answer!.senses.map((s) => s.uk), [[0], [1]], 'a valid reversed answer maps back');
});

test('(2) evidence: a meaning names existing evidence; a use without a translation is unresolved; broken is a reason', () => {
  assert.match(partitionFromAnswer(two, ans([{ evidence: ev([], []), uk: [0, 1], en: [0] }])).protocol!, /no evidence named/);
  assert.match(partitionFromAnswer(two, ans([{ evidence: ev([5]), uk: [0, 1], en: [0] }])).protocol!, /invented example 5/);
  assert.match(partitionFromAnswer(two, ans([{ evidence: ev([0], [3]), uk: [0, 1], en: [0] }])).protocol!, /invented explanation part 3/);
  assert.match(partitionFromAnswer(two, ans([{ evidence: ev(), uk: [], en: [] }, { evidence: ev(), uk: [0, 1], en: [] }])).protocol!, /no Ukrainian variant/,
    'an empty meaning is still an error: such a use goes to unresolved');
  // presse: physical / psychological pressure; «тиснути» fits both, the second use has no variant of its own
  const presse: PartitionCase = { id: 'P', input: { lemma: 'presse', pos: 'verb', uk: ['стискати', 'тиснути'], en: ['squeeze', 'put pressure on'], explanation_uk: 'давити; примушувати',
    examples: [{ nb: 'presse en sitron' }, { nb: 'presse noen til å svare' }] } };
  const a = partitionFromAnswer(presse, ans([{ evidence: ev([0], [0]), uk: [0], en: [0] }], { ambiguous: [1], unresolved: [{ evidence: ev([1], [1]), reason: 'no_matching_translation' }] }));
  assert.equal(a.protocol, null, 'it was «sense 1 has no Ukrainian variant»');
  const d = partitionDecision([a.answer!, a.answer!, a.answer!], 2, 2, { examples: 2, explanation: 2 });
  assert.equal(d.decision, 'partitioned'); assert.deepEqual(d.ambiguous, [1]); assert.deepEqual(d.unresolved, [{ evidence: ev([1], [1]), reason: 'no_matching_translation', linked: 'direct', needs_check: false }]);
  const svikte: PartitionCase = { id: 'S', input: { lemma: 'svikte', pos: 'verb', uk: ['відмовляти', 'переставати', 'працювати'], en: ['bend'], explanation_uk: 'піддаватися', examples: [{ nb: 'knærne sviktet' }] } };
  assert.equal(partitionFromAnswer(svikte, ans([{ evidence: ev([0]), uk: [0], en: [] }], { excluded: [{ uk: 1, reason: 'broken' }, { uk: 2, reason: 'broken' }] })).protocol, null);
  const p = partitionPrompt(two);
  assert.match(p, /"explanation_fragments":\[\{"n":0,"text":"джерело світла"\},\{"n":1,"text":"освітлення"\}\]/);   // C-1218-33: fragments assert.match(p, /"examples":\[\{"n":0,"nb":"slå på lyset!"\}/);
  const sch: any = partitionSchema();
  assert.equal(sch.properties.meanings.items.properties.uk.minItems, 1);
  assert.deepEqual(Object.keys(sch.properties).sort(), ['ambiguous', 'excluded', 'insufficient', 'meanings', 'reason', 'unresolved']);
});

test('(3) the displayed block of Lexin: a phrase stays whole; only the supplementary block lists forms by spaces', () => {
  assert.deepEqual(cleanTranslationSenseGroups('відмовити підкоситися| відмовляти, переставати працювати, підкошуватися'),
    [['відмовляти', 'переставати працювати', 'підкошуватися', 'відмовити', 'підкоситися']], 'it gave «переставати», «працювати»');
  assert.deepEqual(cleanTranslationSenseGroups('поцікавитися задуматися|цікавитися, хотіти дізнатися, задумуватися'),
    [['цікавитися', 'хотіти дізнатися', 'задумуватися', 'поцікавитися', 'задуматися']]);
  assert.deepEqual(cleanTranslationSenseGroups('утримати затримати |утримувати, затримувати'), [['утримувати', 'затримувати', 'утримати', 'затримати']], 'unchanged');
  assert.equal(cleanTranslationText('мочитися (пісяти)'), 'мочитися (пісяти)', 'it gave «мочитися, (пісяти)»');
  assert.equal(cleanTranslationText('змусити замислитися'), 'змусити замислитися');
});

test('(4) idiom texts: brackets by depth; a placeholder is optional; a missing «)» is closed, never a cut to one word', () => {
  const k = parseIdiomText('kjøpe katta i sekken (kjøpe noe og bli lurt (fordi man ikke kontrollerte det først))');
  assert.equal(k.expressionText, 'kjøpe katta i sekken'); assert.equal(k.gloss, 'kjøpe noe og bli lurt (fordi man ikke kontrollerte det først)');
  assert.deepEqual(parseIdiomText('få (noe) i havn (fullføre (noe) (på en god måte)').expressionVariants, ['få i havn', 'få noe i havn'], 'it gave «få»');
  assert.deepEqual(parseIdiomText('se mørkt på (noe)'), { expressionText: 'se mørkt på', expressionVariants: ['se mørkt på', 'se mørkt på noe'], gloss: null, glossTerms: [] });
  assert.deepEqual(parseIdiomText('sette en stopp(er) for (avbryte)').expressionVariants, ['sette en stopp for', 'sette en stopper for']);
  assert.deepEqual(parseIdiomText('(alt går) etter tegningen ((alt går) som planlagt)').expressionVariants, ['etter tegningen', 'alt går etter tegningen']);
  assert.deepEqual(parseIdiomText('holde (et) øye med noen (vokte noen)').expressionVariants, ['holde øye med noen', 'holde et øye med noen']);
});

(globalThis as any).Deno.env.get = (k: string) => ({ SUPABASE_URL: 'https://test.invalid', SUPABASE_SERVICE_ROLE_KEY: 'test' } as any)[k];
(globalThis as any).fetch = async () => { throw new Error('Unexpected network call'); };
await import('../lexin-enrichment-worker/index.ts');
const handler = (globalThis as any).__served;
const holde = JSON.parse(readFileSync(new URL('./fixtures/c1218-31-lexin-holde-1873.json', import.meta.url), 'utf8'));
test('(5) every Lexin row names the field it comes from; a word card has no idiom row', async () => {
  const card = { id: 'card-holde', lemma: 'holde', pos: 'verb' };
  (globalThis as any).__fakeSupabase = {
    async rpc(name: string) { return name === 'd10_lexin_cache_get_v1' ? { data: { result: [holde] }, error: null } : name === 'd10_basis_read_v1' ? { data: { rows: [] }, error: null } : { data: name === 'd10_naob_card_binding_v1' ? [] : null, error: null }; },
    from(table: string) { const q: any = { select() { return q; }, eq() { return q; }, neq() { return q; }, is() { return q; }, not() { return q; }, in() { return q; }, limit() { return q; }, maybeSingle() { return q; },
      then(resolve: any) { return resolve({ data: table === 'lexemes' ? card : [], error: null }); } }; return q; },
  };
  const body = await (await handler(new Request('https://test.invalid', { method: 'POST', body: JSON.stringify({ lemma: 'holde', lexeme_id: 'card-holde', dry_run: true, fresh_since: '2026-12-11T00:00:00Z' }) }))).json();
  assert.equal(body.ok, true, JSON.stringify(body).slice(0, 300));
  const types = new Set(body.translations.map((t: any) => `${t.language_code}:${t.translation_type}:${t.source_node_type}`));
  assert.deepEqual([...types].sort(), ['en:primary:B-lem', 'uk:definition:Ukr-def', 'uk:primary:Ukr-lem']);
});
