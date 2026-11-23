import test from 'node:test';
import assert from 'node:assert/strict';
import { acceptedExampleFields, withAcceptedExample } from '../ai-enrichment-worker/accepted-example.ts';
test('translation retry cannot replace an independently accepted example pair', () => {
 const fixed = acceptedExampleFields({example_nb:'Jeg grep feil.',example_translation_ua:'Я помилився.',
 example_highlights_nb:['grep feil'],example_highlights_uk:['помилився']});
 const corrected = withAcceptedExample({translation_ua:['помилятися'],example_nb:'wrong',example_translation_ua:'wrong'},fixed);
 assert.equal(corrected.example_nb,'Jeg grep feil.');
 assert.equal(corrected.example_translation_ua,'Я помилився.');
 assert.deepEqual(corrected.translation_ua,['помилятися']);
});
test('an incomplete pair cannot be preserved as independently accepted', () => {
 assert.throws(()=>acceptedExampleFields({example_nb:'Jeg grep feil.'}),/PAIR_REQUIRED/);
});
