import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import ts from 'typescript';
import { analysisInputEntries, isUnitAuditInput, expressionInputKey, analysisUnitQuery } from '../services/analysisInput.ts';
test('comma-separated expression list including line breaks uses full audit', () => {
  const input = 'gi tål, \ngi svikt, \nå være glad i, \ngripe ut av lufta';
  assert.equal(isUnitAuditInput(input), true);
  assert.deepEqual(analysisInputEntries(input), ['gi tål','gi svikt','å være glad i','gripe ut av lufta']);
});
test('exact whole expression uses unit audit', () => {
  assert.equal(isUnitAuditInput('å være glad i', true), true);
  assert.equal(expressionInputKey('å være glad i'), expressionInputKey('være glad i'));
});
test('ordinary text retains text path', () => {
  assert.equal(isUnitAuditInput('Jeg er glad i musikk.'), false);
  assert.equal(isUnitAuditInput('Jeg er glad i musikk'), false);
  assert.equal(isUnitAuditInput('En setning, og en annen.'), false);
});
test('single word and noun article retain full audit', () => {
  assert.equal(isUnitAuditInput('bør'), true);
  assert.equal(isUnitAuditInput('en bok'), true);
});

test('noun articles normalize while full expressions keep their leading article', () => {
  assert.equal(analysisUnitQuery('en bok'), 'bok');
  assert.equal(analysisUnitQuery('ei jente'), 'jente');
  assert.equal(analysisUnitQuery('et hus'), 'hus');
  assert.equal(analysisUnitQuery('en sterk en'), 'en sterk en');
  assert.equal(analysisUnitQuery('en glad laks'), 'en glad laks');
  assert.equal(analysisUnitQuery('en gang i blant'), 'en gang i blant');
  assert.equal(analysisUnitQuery('en masse', true), 'en masse');
  assert.equal(analysisUnitQuery('å være glad i'), 'være glad i');
  assert.deepEqual(analysisInputEntries('en bok, en sterk en, ta på seg').map(v => analysisUnitQuery(v)),
    ['bok','en sterk en','ta på seg']);
});

test('the screen sends complete expressions and still normalizes a noun before audit', async () => {
  const screen = readFileSync(new URL('../app/(tabs)/reading.tsx', import.meta.url), 'utf8');
  const start = screen.indexOf('      let exactExpression = false;', screen.indexOf('async function checkWord'));
  const stop = screen.indexOf('      if(!queries.length)', start);
  assert.ok(start > 0 && stop > start);
  const body = ts.transpile(screen.slice(start, stop), {target:ts.ScriptTarget.ES2022});
  const run = (input: string, matches: any[]) => new Function('wordQuery','searchWordWithForms',
    'analysisInputEntries','expressionInputKey','isUnitAuditInput','analysisUnitQuery','runAnalysis',
    'return (async () => {' + body + '; return queries;})()')(input,async () => matches,
      analysisInputEntries,expressionInputKey,isUnitAuditInput,analysisUnitQuery,async () => {});
  assert.deepEqual(await run('en sterk en',[{lemma:'en sterk en',pos:'expression'}]), ['en sterk en']);
  assert.deepEqual(await run('en bok',[{lemma:'bok',display_form:'en bok',pos:'noun'}]), ['bok']);
  assert.deepEqual(await run('en masse',[{lemma:'en masse',pos:'expression'}]), ['en masse']);
  assert.deepEqual(await run('en bok, en masse',[{lemma:'en masse',pos:'expression'}]), ['bok','en masse']);
  assert.deepEqual(await run('en bok, en sterk en, å være glad i',[]), ['bok','en sterk en','være glad i']);
  assert.equal(await run('Jeg er glad i musikk.',[]), undefined);
});
