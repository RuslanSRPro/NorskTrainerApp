// C-1119-05: search strings, Spraakbanken parts and the NB API answer of the frequency worker.
//   node --experimental-strip-types --test supabase/functions/tests/frequency-terms.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import {
  fnv1a32, partsOf, expandVariants, expressionTerms, wordTerms, parseNbNgram, lookupExact, lookupPattern, zipfOf,
} from '../frequency-level-worker/terms.ts';

test('FNV-1a and the parts are the same as in the cutting script 646 (Python)', () => {
  assert.equal(fnv1a32('gå'), 2818620622); assert.equal(fnv1a32('hånd'), 4175964433);
  const heads = { i: 7, ha: 3 };
  assert.deepEqual(partsOf(wordTerms('gå')[0], heads), [3278]);
  assert.deepEqual(partsOf(expressionTerms('gikk i stykker')[0], heads), [1963]);
  assert.deepEqual(partsOf(expressionTerms('i hende')[0], heads), [1495]);          // head: first + second word
  const slotSecond = expressionTerms('ha noe på hånden').find((t) => t.pattern)!;   // head + pattern second word
  assert.deepEqual(partsOf(slotSecond, heads).sort((a, b) => a - b), [209, 3096, 3499]);
});

test('variants: alternatives, optional part in the middle (both), at the edge (only the shorter)', () => {
  assert.deepEqual(expandVariants('[være|stå] for hånden'), ['være for hånden', 'stå for hånden']);
  assert.deepEqual(expandVariants('gå (under) seil').sort(), ['gå seil', 'gå under seil']);
  assert.deepEqual(expandVariants('gå i [surr|tull] (for)'), ['gå i surr', 'gå i tull']);
  assert.deepEqual(expandVariants('ikke kunne se (en) hånd [for|foran] seg').sort(),
    ['ikke kunne se en hånd for seg', 'ikke kunne se en hånd foran seg', 'ikke kunne se hånd for seg', 'ikke kunne se hånd foran seg'].sort());
  assert.deepEqual(expandVariants('å gå glipp av'), ['gå glipp av']);
});

test('expression: forms of the first verb; literal terms go to the API when 1-3 words', () => {
  const t = expressionTerms('gå i stykker', ['gå', 'går', 'gikk', 'gått']);
  assert.deepEqual(t.map((x) => x.text).sort(), ['gikk i stykker', 'gå i stykker', 'gått i stykker', 'går i stykker'].sort());
  assert.ok(t.every((x) => x.api && x.sb && x.pattern === null));
  const long = expressionTerms('gå med livet i hendene', []);
  assert.equal(long[0].api, false); assert.equal(long[0].sb, true);
});

test('expression: a noe / noen slot inside -> pattern (Spraakbanken only); at the end -> dropped; at the start -> none', () => {
  const t = expressionTerms('ta noe i egne hender', ['ta', 'tok']);
  assert.ok(t.every((x) => x.pattern && !x.api && x.first));
  const re = new RegExp(t.find((x) => x.first === 'tok')!.pattern!, 'u');
  assert.ok(re.test('tok saken i egne hender')); assert.ok(re.test('tok hele saken i egne hender'));
  assert.ok(!re.test('tok i egne hender'));
  const end = expressionTerms('gå på noe', []);
  assert.deepEqual(end.map((x) => x.text), ['gå på']);
  assert.deepEqual(expressionTerms('noe å gå på', []), []);
});

test('expression: seg / sin -> pronoun pattern for Spraakbanken + literal copy for the API (no double count)', () => {
  const t = expressionTerms('gni seg i hendene', []);
  assert.equal(t.length, 1);                      // 4 words: no API copy, only the pattern
  assert.ok(t[0].pattern && t[0].sb && !t[0].api); assert.ok(new RegExp(t[0].pattern!, 'u').test('gni meg i hendene'));
  const short = expressionTerms('glede seg', []);
  assert.ok(short.some((x) => x.text === 'glede seg' && x.api && !x.sb));
});

test('a comma: never sent to the API (its terms are comma-separated)', () => {
  const t = expressionTerms('øye for øye, tann for tann', []);
  assert.equal(t.length, 1); assert.equal(t[0].api, false); assert.equal(t[0].text, 'øye for øye , tann for tann');
});

test('word terms: lemma + forms, lower case, no spaces', () => {
  assert.deepEqual(wordTerms('Bok', ['boka', 'boken', 'bok', 'en bok']).map((x) => x.text).sort(), ['bok', 'boka', 'boken']);
});

test('NB API: y is a percent per year -> per million over 1990-2021, other years ignored', () => {
  const m = parseNbNgram([{ key: 'Og', values: [{ x: '2000', y: 1.77, f: 30000000 }, { x: '1950', y: 5, f: 1 }] },
    { key: 'hus', values: [] }, null]);
  assert.equal(Math.round(m.get('og')!.ipm), Math.round(1.77 / 32 * 1e4));
  assert.equal(m.get('og')!.raw, 30000000);
  assert.equal(m.get('hus')!.ipm, 0);
  assert.equal(zipfOf(1), 3); assert.equal(zipfOf(0), null);
});

test('lookup in a part text: exact line (never inside a longer n-gram) and line patterns', () => {
  const text = '4\t70\tvil gå i stykker\n3\t40\tgå i stykker\n3\t25\tgikk i stykker\n5\t30\ttok saken i egne hender\n6\t22\ttok hele saken i egne hender\n';
  assert.equal(lookupExact(text, 'gå i stykker'), 40);
  assert.equal(lookupExact(text, 'gikk i stykker'), 25);
  assert.equal(lookupExact(text, 'gått i stykker'), 0);
  const pat = expressionTerms('ta noe i egne hender', ['tok']).find((t) => t.first === 'tok')!.pattern!;
  assert.equal(lookupPattern(text, pat), 52);
});

test('alternatives of the first word each get their own verb forms ({verb: forms})', () => {
  const t = expressionTerms('[ha|få] hånd om', { ha: ['ha', 'har', 'hadde'], få: ['få', 'fikk'] });
  assert.deepEqual(t.map((x) => x.text).sort(), ['fikk hånd om', 'få hånd om', 'ha hånd om', 'hadde hånd om', 'har hånd om'].sort());
});
