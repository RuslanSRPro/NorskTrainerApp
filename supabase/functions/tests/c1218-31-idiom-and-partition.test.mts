// C-1218-31: the check of C-1218-30 (18.12.2026). (1) holde 1873: an idiom text with an optional word in brackets
// («holde (et) øye med noen (vokte noen)») was cut at its first bracket to «holde», the lemma of the word card - the translation of
// the expression was stored as a translation of the word. (2) Step A: a Ukrainian variant may stay unbound as ambiguous; the English
// of a sense must be a list without repeats; an honest abstention is an answer; a claim of insufficient data that stops an agreed
// partition is counted.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test <this file>
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { parseIdiomText } from '../_shared/lexin-idiom-text.ts';
import { idiomMatches } from '../_shared/d10-lexin-ru.ts';
import { partitionDecision, partitionError, type PartitionAnswer } from '../_shared/sense-partition.ts';
import { partitionPrompt, partitionFromAnswer, partitionSchema, type PartitionCase } from '../ai-review-experiment/lexin-partition.ts';

test('an idiom text: the gloss is the final bracket; an optional word inside stays in the expression', () => {
  const h = parseIdiomText('holde (et) øye med noen (vokte noen)');
  assert.equal(h.expressionText, 'holde øye med noen', 'it gave «holde»');
  assert.deepEqual(h.expressionVariants, ['holde øye med noen', 'holde et øye med noen']); assert.equal(h.gloss, 'vokte noen');
  assert.deepEqual(parseIdiomText('legge merke til (observere, se)'), { expressionText: 'legge merke til', expressionVariants: ['legge merke til'], gloss: 'observere, se', glossTerms: ['observere', 'se'] });
  assert.equal(parseIdiomText('ta del i').gloss, null);
  assert.deepEqual(parseIdiomText('ta (en) tur').expressionVariants, ['ta tur', 'ta en tur']);
});

test('the Russian fallback does not give the word card the translation of an idiom either', () => {
  const nodes = [{ id: 1873, type: 'E-lem', text: 'holde' }, { id: 1873, type: 'E-idi', text: 'holde (et) øye med noen (vokte noen)', index: 0 },
    { id: 1873, type: 'B-idi', text: 'keep an eye on somebody (guard somebody)', index: 0 }] as any;
  assert.equal(idiomMatches(nodes, 'holde').length, 0, 'it matched the word card «holde»');
  assert.equal(idiomMatches(nodes, 'holde øye med noen').length, 1, 'the expression card finds its own');
  assert.equal(idiomMatches(nodes, 'holde et øye med noen').length, 1);
});

// the worker on the real Lexin answer for «holde» entry 1873 (cache 18.12): no idiom translation among the word's translations
(globalThis as any).Deno.env.get = (k: string) => ({ SUPABASE_URL: 'https://test.invalid', SUPABASE_SERVICE_ROLE_KEY: 'test' } as any)[k];
(globalThis as any).fetch = async () => { throw new Error('Unexpected network call'); };
await import('../lexin-enrichment-worker/index.ts');
const handler = (globalThis as any).__served;
const holde = JSON.parse(readFileSync(new URL('./fixtures/c1218-31-lexin-holde-1873.json', import.meta.url), 'utf8'));
test('the worker: the word card «holde» keeps only the translations of the word', async () => {
  const card = { id: 'card-holde', lemma: 'holde', pos: 'verb' };
  const written: any[] = [];
  const client = {
    async rpc(name: string) {
      if (name === 'd10_lexin_cache_get_v1') return { data: { result: [holde] }, error: null };
      if (name === 'd10_homograph_main_forms_v1') return { data: null, error: null };
      if (name === 'd10_naob_card_binding_v1') return { data: [], error: null };
      if (name === 'd10_basis_read_v1') return { data: { rows: [] }, error: null };
      return { data: true, error: null };
    },
    from(table: string) {
      let op = 'select', row: any;
      const q: any = { select() { return q; }, eq() { return q; }, neq() { return q; }, is() { return q; }, not() { return q; }, in() { return q; },
        limit() { return q; }, maybeSingle() { return q; }, upsert(r: any) { op = 'upsert'; row = r; return q; }, delete() { op = 'delete'; return q; },
        then(resolve: any) {
          if (op === 'upsert' && table === 'entity_translations') written.push(row);
          if (table === 'lexemes' && op === 'select') return resolve({ data: card, error: null });
          return resolve({ data: op === 'select' ? [] : null, error: null });
        } };
      return q;
    },
  };
  (globalThis as any).__fakeSupabase = client;
  const res = await handler(new Request('https://test.invalid', { method: 'POST', body: JSON.stringify({ lemma: 'holde', lexeme_id: 'card-holde', dry_run: true, fresh_since: '2026-12-11T00:00:00Z' }) }));
  const body = await res.json();
  assert.equal(body.ok, true, JSON.stringify(body).slice(0, 400));
  const uk = body.translations.filter((t: any) => t.language_code === 'uk' && t.translation_type === 'primary').map((t: any) => t.translation);
  const en = body.translations.filter((t: any) => t.language_code === 'en' && t.translation_type === 'primary').map((t: any) => t.translation);
  assert.ok(uk.includes('утримувати'), JSON.stringify(uk));
  assert.ok(!uk.some((t: string) => t.includes('під наглядом')), 'the translation of «holde (et) øye med noen» is not a translation of «holde»: ' + JSON.stringify(uk));
  assert.ok(!en.some((t: string) => t.startsWith('keep an eye')), JSON.stringify(en));
  assert.equal(body.idiom_matches, 0);
  assert.ok(body.translations.every((t: any) => t.translation_type !== 'primary' || t.source_pos === 'verb'), 'every word translation has its part of speech');
});

const tear = (o: Partial<PartitionAnswer> = {}): PartitionAnswer => ({ senses: [{ uk: [0, 1, 2, 3], en: [0] }, { uk: [4, 5], en: [1] }], ...o });
test('step A: an ambiguous Ukrainian variant stays unbound and is accounted for', () => {
  // vekke 33368: «пробуджувати» (6) may be «wake» or «arouse»
  const a: PartitionAnswer = { senses: [{ uk: [0, 4, 5], en: [0] }, { uk: [1, 2, 3, 7], en: [] }], ambiguous: [6] };
  assert.equal(partitionError(a, 8, 1), null);
  const d = partitionDecision([a, structuredClone(a), { ...structuredClone(a), senses: [{ uk: [7, 3, 2, 1], en: [] }, { uk: [5, 4, 0], en: [0] }] }], 8, 1);
  assert.equal(d.decision, 'partitioned'); assert.deepEqual(d.ambiguous, [6]); assert.equal(d.unstable, false);
  assert.match(partitionError({ ...a, ambiguous: [6, 0] }, 8, 1)!, /0 given twice/);
  assert.match(partitionError({ ...a, ambiguous: [9] }, 8, 1)!, /invented ambiguous variant 9/);
});

test('step A: the English of a sense is a list without repeats; a missing field or another type is an error', () => {
  assert.match(partitionError({ senses: [{ uk: [0, 1, 2, 3], en: 'tear' as any }, { uk: [4, 5], en: [] }] }, 6, 2)!, /not a list/);
  assert.match(partitionError({ senses: [{ uk: [0, 1, 2, 3] } as any, { uk: [4, 5], en: [] }] }, 6, 2)!, /no English field/);
  assert.match(partitionError({ senses: [{ uk: [0, 1, 2, 3], en: [0, 0] }, { uk: [4, 5], en: [] }] }, 6, 2)!, /repeated inside sense 0/);
  assert.equal(partitionError({ senses: [{ uk: [0, 1, 2, 3], en: [] }, { uk: [4, 5], en: [] }] }, 6, 2), null, 'an empty list is no English of its own');
});

test('step A: an honest abstention with no partition is an answer, not a failure; a stopped agreement is counted', () => {
  const none: PartitionAnswer = { senses: [], insufficient: 'mixed_senses' };
  assert.equal(partitionError(none, 6, 2), null, 'it was «sense lost»');
  const d = partitionDecision([none, none, none], 6, 2);
  assert.equal(d.decision, 'check_basis'); assert.equal(d.incomplete, false); assert.equal(d.protocol_errors.length, 0);
  const b = partitionDecision([tear(), tear(), none], 6, 2);
  assert.equal(b.decision, 'check_basis'); assert.equal(b.blocked_by_insufficient, true, 'two agreeing answers stopped by one');
  assert.equal(partitionDecision([tear(), none, none], 6, 2).blocked_by_insufficient, false);
});

const lys: PartitionCase = { id: 'A20', input: { lemma: 'lys', pos: 'noun', uk: ['світло', 'свічка'], en: ['light'], explanation_uk: 'джерело світла, освітлення',
  examples: [{ nb: 'levende lys' }, { nb: 'slå på lyset!', uk: null }], other_groups: [] } };
test('the step A experiment: the model sees the data only; a reversed order is mapped back; a bad answer is no vote', () => {
  const p = partitionPrompt(lys);
  assert.match(p, /"ukrainian_group":\[\{"n":0,"uk":"світло"\},\{"n":1,"uk":"свічка"\}\]/); assert.match(p, /levende lys/);
  assert.ok(!/A20|two_senses|reference|expected/.test(p.split('DATA:')[1]), 'no case id, category or expected answer in the data');
  const rev = { ...lys, input: { ...lys.input, order: 'reverse' as const } };
  assert.match(partitionPrompt(rev), /"ukrainian_group":\[\{"n":0,"uk":"свічка"\},\{"n":1,"uk":"світло"\}\]/);
  // in the reversed order «свічка» is shown as 0: the answer is mapped back to the numbers of the group
  const r = partitionFromAnswer(rev, { meanings: [{ evidence: { examples: [0], explanation: [] }, uk: [1], en: [0] }, { evidence: { examples: [1], explanation: [] }, uk: [0], en: [] }], unresolved: [], excluded: [], ambiguous: [], insufficient: 'none', reason: 'x' });   // v2 format (C-1218-32)
  assert.equal(r.protocol, null); assert.deepEqual(r.answer!.senses.map((x) => ({ uk: x.uk, en: x.en })), [{ uk: [0], en: [0] }, { uk: [1], en: [] }]);
  const E = { examples: [0], explanation: [] };
  assert.match(partitionFromAnswer(lys, { meanings: [{ evidence: E, uk: [0], en: [0] }], unresolved: [], excluded: [], ambiguous: [], insufficient: 'none', reason: '' }).protocol!, /1 lost/);
  assert.match(partitionFromAnswer(lys, { meanings: [{ evidence: E, uk: [0, 7], en: [] }, { evidence: E, uk: [1], en: [] }], unresolved: [], excluded: [], ambiguous: [], insufficient: 'none', reason: '' }).protocol!, /invented/);
  assert.equal(partitionFromAnswer(lys, { meanings: [], unresolved: [], excluded: [], ambiguous: [], insufficient: 'cannot_separate', reason: '' }).protocol, null, 'an abstention is an answer');
  assert.equal(partitionFromAnswer(lys, { meanings: [] }).protocol, 'answer_shape');
  const sch: any = partitionSchema(); assert.deepEqual(Object.keys(sch.properties).sort(), ['ambiguous', 'excluded', 'insufficient', 'meanings', 'reason', 'unresolved']);
});
