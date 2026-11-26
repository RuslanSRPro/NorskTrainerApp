// C-1123-39: the finite-form check does not fire after an inverted auxiliary
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { exampleTargetError } from '../ai-enrichment-worker/example-target.ts';

const context = JSON.stringify({ lemma: 'uttale', pos: 'verb', example_morphology: { status: 'available', lemma: 'uttale', pos: 'verb',
  complete: true, forms: [{ form_key: 'infinitive', value: 'uttale' }, { form_key: 'present', value: 'uttaler' },
    { form_key: 'preterite', value: 'uttalte' }, { form_key: 'past_participle', value: 'uttalt' }] } });
const err = (example_nb: string) => exampleTargetError({ lemma: 'uttale', pos: 'verb', context, missing: ['example'], answer: { example_nb } });

test('after an inverted modal the infinitive is right', () => {
  assert.equal(err('hvordan skal jeg uttale dette ordet på norsk?'), null);
  assert.equal(err('Har du uttalt deg om saken?'), null);
});

test('a non-finite form right after the subject is still refused', () => {
  assert.match(String(err('Jeg uttale ordet feil.')), /AI_EXAMPLE_FINITE_FORM_MISMATCH/);
  assert.equal(err('Jeg uttaler ordet feil.'), null);
});
