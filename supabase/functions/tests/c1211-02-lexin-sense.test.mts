// C-1211-02: Lexin entries between homonym cards (decided 11.12.2026; plan decisions/C-1211-02-lexin-homonym-sense.md).
//  - forms: mutually exclusive outcomes fits / unknown / excluded; missing forms never give a sibling an exclusive right
//  - the calibration sample (18 groups, 33 pairs, sources checked by the user) gives exactly the expected outcomes
//  - per card: taken entries, held entries (ambiguous / insufficient keep their rows, no cleanup), the R9 mark
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test supabase/functions/tests/c1211-02-lexin-sense.test.mts
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
const { formOutcome, assignLexinEntries, cardLexinPlan } = await import('../_shared/d10-lexin-sense.ts');
const { articleExplanations } = await import('../_shared/d10-homograph-cards.ts');
const { parseLexinMorphology, cardFormWords } = await import('../_shared/d10-lexin-homograph-forms.ts');
const { lexinLemmaKey } = await import('../_shared/lexin-lemma.ts');

const sample = JSON.parse(readFileSync(new URL('./fixtures/c1211-02-lexin-sense-sample.json', import.meta.url), 'utf8'));
const POS: Record<string, string> = { noun: 'substantiv', verb: 'verb', adjective: 'adjektiv' };

// the inputs exactly as the worker builds them (lexin-enrichment-worker, C-1211-02 block)
function groupInput(g: any, override?: (c: any) => Partial<{ forms: Set<string>; explanations: string[] | null }>) {
  const cards = g.cards.map((c: any) => ({ id: c.key, forms: cardFormWords(c.forms),
    explanations: c.articles.length ? c.articles.flatMap((a: any) => articleExplanations(a.definitions)) : null, ...(override?.(c) ?? {}) }));
  const byEntry = new Map<number, any[]>();
  for (const n of g.lexin) { if (!byEntry.has(n.entry)) byEntry.set(n.entry, []); byEntry.get(n.entry)!.push(n); }
  const of = (b: any[], ...types: string[]) => b.filter((n) => types.includes(n.type));
  const entries = [...byEntry].filter(([, b]) => of(b, 'E-lem', 'N-lem').some((n) => lexinLemmaKey(n.text) === lexinLemmaKey(g.lemma)) &&
      (of(b, 'E-kat', 'N-kat').find((n) => n.text?.trim())?.text ?? '').trim().toLowerCase() === POS[g.pos])
    .map(([id, b]) => ({ id, forms: parseLexinMorphology(of(b, 'E-mor', 'N-mor').map((n) => n.text).join(' ')),
      definition: of(b, 'E-def', 'N-def').map((n) => n.text).join(' ; '),
      examples: of(b, 'E-eks', 'N-eks', 'E-idi', 'N-idi').map((n) => n.text).join(' ; ') }));
  return { cards, entries };
}
const group = (lemma: string) => sample.groups.find((g: any) => g.lemma === lemma);
const decide = (lemma: string, override?: Parameters<typeof groupInput>[1]) => {
  const { cards, entries } = groupInput(group(lemma), override);
  return assignLexinEntries(lemma, entries, cards);
};

test('forms: exact match = fits; only the lemma = unknown; empty = unknown; a form the entry lacks = excluded', () => {
  assert.equal(formOutcome(['styr', 'styret'], new Set(['styr', 'styret']), 'styr'), 'fits');
  assert.equal(formOutcome(['styret'], new Set(['styr']), 'styr'), 'unknown');
  assert.equal(formOutcome(['styret'], new Set(), 'styr'), 'unknown');
  assert.equal(formOutcome(['bok', 'boka', 'bøker'], new Set(['bok', 'boka', 'boker', 'bokene']), 'bok'), 'excluded');
  assert.equal(formOutcome([], new Set(['bok', 'boka']), 'bok'), 'excluded', 'an entry without inflection proves nothing for a full card');
});

test('missing forms of one homonym never give the sibling an exclusive right (styr: II has only the lemma)', () => {
  const d = decide('styr').find((x: any) => x.entry === 12600)!;
  assert.deepEqual(d.forms, { '-': 'fits', II: 'unknown' });
  assert.equal(d.outcome, 'sense', 'decided by the sense, not by the forms');
  assert.equal(d.card, 'II');
  assert.deepEqual(d.evidence!.II.definition, ['kontroll', 'styring']);
  assert.deepEqual(d.evidence!['-'].definition, []);
});

test('the calibration sample: 33 pairs, every outcome as checked against the sources', () => {
  const got: any[] = [];
  for (const g of sample.groups) for (const d of decide(g.lemma)) got.push({ lemma: g.lemma, entry: d.entry, outcome: d.outcome, card: d.card });
  const key = (x: any) => `${x.lemma}|${x.entry}`;
  const byKey = new Map(got.map((x) => [key(x), x]));
  assert.equal(sample.expected.length, 33);
  for (const e of sample.expected) assert.deepEqual(byKey.get(key(e)), e, key(e));
  const sum = (o: string) => sample.expected.filter((e: any) => e.outcome === o).length;
  assert.deepEqual({ forms: sum('forms'), sense: sum('sense'), ambiguous: sum('ambiguous'), none: sum('none') },
    { forms: 24, sense: 5, ambiguous: 2, none: 2 });
});

test('fryse 35899 is decided by the forms; its sense alone would NOT be decisive (one shared word «kald» only)', () => {
  const d = decide('fryse').find((x: any) => x.entry === 35899)!;
  assert.equal(d.outcome, 'forms'); assert.equal(d.card, 'II');
  const noForms = decide('fryse', () => ({ forms: new Set<string>() })).find((x: any) => x.entry === 35899)!;
  assert.notEqual(noForms.outcome, 'sense', 'the sense rule must not claim confidence here: ' + JSON.stringify(noForms.evidence));
  assert.deepEqual(noForms.evidence!['-'].definition, ['kald'], 'one shared word only - below MIN_EVIDENCE');
});

test('styr: d80e218c (57977) loses 12600, keeps a second valid entry and is cleaned up; the result repeats', () => {
  const g = group('styr');
  const { cards, entries } = groupInput(g);
  // a second, valid Lexin entry of the bråk sense on the main card (same inflection as 12600)
  const second = { id: 99001, forms: ['styret', 'styra', 'styrene'], definition: 'bråk, spetakkel', examples: 'ståk og styr' };
  const run = () => assignLexinEntries('styr', [...entries, second], cards);
  const first = run();
  const main = cardLexinPlan(first, '-'), two = cardLexinPlan(first, 'II');
  assert.deepEqual([...main.allowed].sort(), [99001], 'the main card keeps only its own entry');
  assert.equal(main.cleanup, true, 'its stale rows of 12600 are removed by the existing cleanup');
  assert.equal(main.review, null);
  assert.deepEqual([...two.allowed], [12600]);
  assert.deepEqual(run(), first, 'a repeated pass decides the same');
});

test('stille 4602 (stille krav): ambiguous -> held on the main card, nothing copied to IV, no cleanup, R9 mark', () => {
  const d = decide('stille');
  assert.equal(d.find((x: any) => x.entry === 4602)!.outcome, 'ambiguous');
  const main = cardLexinPlan(d, '-'), iv = cardLexinPlan(d, 'IV');
  assert.ok(!main.allowed.has(4602) && !iv.allowed.has(4602), 'no new confirmation for 4602 anywhere');
  assert.ok(main.allowed.has(4601), '4601 stays on the main card');
  assert.ok(iv.allowed.has(30968), '30968 (dempe, lindre) goes to IV');
  assert.deepEqual(main.held, [4602]);
  assert.equal(main.cleanup, false, 'the rows of 4602 stay - the cleanup of the card is skipped');
  assert.equal(main.review, 'lexin_r9_sense_ambiguous');
});

test('an article that could not be read -> insufficient: rows kept, no cleanup, its own R9 reason', () => {
  const d = decide('styr', (c) => c.key === 'II' ? { explanations: null } : {});
  assert.equal(d.find((x: any) => x.entry === 12600)!.outcome, 'insufficient');
  const main = cardLexinPlan(d, '-');
  assert.equal(main.cleanup, false);
  assert.equal(main.review, 'lexin_r9_data_insufficient');
});

test('bok I/II: separated by the forms (book -> the main card, beech card gets no Lexin entry, R9 mark as before)', () => {
  const d = decide('bok');
  assert.deepEqual(d.find((x: any) => x.entry === 506), { entry: 506, outcome: 'forms', card: '-', forms: { '-': 'fits', II: 'excluded' } });
  const two = cardLexinPlan(d, 'II');
  assert.equal(two.allowed.size, 0); assert.equal(two.cleanup, true); assert.equal(two.review, 'lexin_r9_no_entry_fits');
});

test('the worker uses the group decision: no per-card form check on a homonym card, no cleanup while an entry is held', () => {
  const src = readFileSync(new URL('../lexin-enrichment-worker/index.ts', import.meta.url), 'utf8');
  assert.match(src, /assignLexinEntries\(normalizedLemma, senseEntries, senseCards\)/);
  assert.match(src, /if \(!posBlocked && homographCardForms && !r9Allowed\)/, 'the old D3 check only without the group decision');
  assert.match(src, /if \(!r9CleanupAllowed\) \{ \(results\[table\] as any\)\.cleanup_skipped = 'lexin_r9_entry_held'; return; \}/);
  assert.ok(!/selectR9Entries\(/.test(src), 'the old per-card R9 selection is no longer called');
});

test('a partial Lexin answer cannot authorize cleanup of a homonym card', async () => {
  const { completeHomonymAnswer } = await import('../lexin-enrichment-worker/homonym-answer.ts');
  const section = [{ id: 12600, type: 'E-lem', text: 'styr' }, { id: 12600, type: 'E-kat', text: 'substantiv' }];
  assert.equal(completeHomonymAnswer({ result: [section], resArray: [] }), true);
  for (const bad of [null, {}, { result: [section], error: 'unavailable' }, { result: [[section[0]]] }, { result: [section, null] }]) {
    assert.equal(completeHomonymAnswer(bad), false);
  }
});
