import test from 'node:test';
import assert from 'node:assert/strict';
import { norwegianExample, translatedNorwegianExample } from '../_shared/example-evidence.ts';
test('Norwegian source example alone does not satisfy translated pair completeness', () => {
 const row = {language_code:'nb',example_text:'Hun gav ham inn.',translation_uk:null};
 assert.equal(norwegianExample(row),true);
 assert.equal(translatedNorwegianExample(row),false);
 assert.equal(translatedNorwegianExample({...row,translation_uk:'Вона його насварила.'}),true);
});
test('blank and nonlinguistic translation do not make a complete pair', () => {
 for(const translation_uk of ['', ' ', 'https://example.com']) {
 assert.equal(translatedNorwegianExample({language_code:'nb',example_text:'Hun gav ham inn.',translation_uk}),false);
 }
});
