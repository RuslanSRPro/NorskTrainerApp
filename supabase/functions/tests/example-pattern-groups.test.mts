// C-1123-17: optional groups of several words in an expression lemma; model highlight repair split once.
import test from 'node:test';
import assert from 'node:assert/strict';
import { examplePattern, targetHighlightError } from '../ai-enrichment-worker/example-target.ts';
import { applyModelHighlightRepair } from '../ai-enrichment-worker/highlight-repair.ts';
const show = (l: string) => examplePattern(l).map(p => (p.optional ? '(' : '') + p.kind[0] + ':' + p.forms.join('|') + (p.optional ? ')' : '')).join(' ');
test('a group with a slot is split into its own optional parts; the first word becomes the head', () => {
  assert.equal(show('(gjøre noe) til sin fordel'), '(f:gjøre) (s:noe) f:til f:sin f:fordel');
  assert.equal(show('tro seg til (å gjøre noe)'), 'f:tro r:meg|deg|seg|oss|dere f:til (f:å) (f:gjøre) (s:noe)');
  assert.equal(show('gå i svart (for noen)'), 'f:gå f:i f:svart (f:for) (s:noen)');
});
test('"eller" inside a group = alternatives of one part; plain groups stay one literal sequence (as before)', () => {
  assert.equal(show('kjenne til (noen eller noe)'), 'f:kjenne f:til (s:noen|noe)');
  assert.equal(show('ta sitt (eller noes) kors (opp)'), 'f:ta f:sitt (f:noes) f:kors (f:opp)');
  assert.equal(show('ha (et varmt) brød i ovnen'), 'f:ha (f:et varmt) f:brød f:i f:ovnen');
  assert.equal(show('få (av moren)'), 'f:få (f:av moren)');
});
test('patterns without groups are unchanged', () => {
  assert.equal(show('dekke av bordet'), 'f:dekke f:av f:bordet');
  assert.equal(show('kjenne på seg'), 'f:kjenne f:på r:meg|deg|seg|oss|dere');
  assert.equal(show('gi noe ut for (å være)'), 'f:gi s:noe f:ut f:for (f:å være)');
});
test('(gjøre noe) til sin fordel: highlight with gjøre is no longer a code mismatch (slot -> model review)', () => {
  const input = { lemma: '(gjøre noe) til sin fordel', pos: 'expression', context: '{}', missing: ['example'],
    answer: { example_nb: 'Hun gjorde situasjonen til sin fordel.', example_translation_ua: 'Вона обернула ситуацію на свою користь.',
      example_highlights_nb: ['gjorde', 'til sin fordel'], example_highlights_uk: ['обернула', 'на свою користь'] } };
  assert.equal(targetHighlightError(input as any), null);
});
test('dekke av bordet: a model repair joining words across "vi" is split once; invalid repairs stay invalid', () => {
  const answer = { example_nb: 'Etter middagen dekket vi av bordet.', example_translation_ua: 'Після вечері ми прибрали зі столу.' };
  const fixed = applyModelHighlightRepair(answer, { example_highlights_nb: ['dekket av bordet'], example_highlights_uk: ['прибрали зі столу'] });
  assert.deepEqual(fixed.example_highlights_nb, ['dekket', 'av bordet']);
  assert.deepEqual(fixed.example_highlights_uk, ['прибрали зі столу']);
  assert.throws(() => applyModelHighlightRepair(answer, { example_highlights_nb: ['ryddet bordet'], example_highlights_uk: ['прибрали'] }));
  const ok = applyModelHighlightRepair(answer, { example_highlights_nb: ['dekket', 'av bordet'], example_highlights_uk: ['прибрали зі столу'] });
  assert.deepEqual(ok.example_highlights_nb, ['dekket', 'av bordet']);
});
