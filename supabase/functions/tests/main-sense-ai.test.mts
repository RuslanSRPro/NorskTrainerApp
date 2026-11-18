// C-1117-21: main-sense-ai-worker - prompt and answer check.
//   node --experimental-strip-types --test supabase/functions/tests/main-sense-ai.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { buildPrompt, parseAnswers, type Item } from '../main-sense-ai-worker/prompt.ts';

const sette: Item = { id: 'a1', lemma: 'sette', pos: 'verb', entries: [
  { id: '4603', definition: 'stille inn på en bestemt måte', uk: ['настроювати'], en: [] },
  { id: '4780', definition: 'plassere', uk: ['ставити'], en: ['put'] },
  { id: '4781', definition: 'forberede en tekst til trykking', uk: ['набирати'], en: [] }] };
const vare: Item = { id: 'a2', lemma: 'vare', pos: 'noun', entries: [
  { id: '5356', definition: 'forvaring, beskyttelse', uk: ['догляд'], en: [] },
  { id: '5357', definition: 'noe som blir kjøpt og solgt', uk: ['товар'], en: [] }] };

test('the prompt lists every entry with its id, definition and translations', () => {
  const p = buildPrompt([sette, vare]);
  assert.match(p, /1\. "sette" \(verb\)\n   \[4603\] \| definition: stille inn/);
  assert.match(p, /\[4780\] \| definition: plassere \| Ukrainian: ставити \| English: put/);
  assert.match(p, /2\. "vare" \(noun\)/);
  assert.match(p, /MOST COMMON/);
});

test('an answer is taken only with an entry id of the same word', () => {
  const r = parseAnswers([sette, vare], [
    { ref: 1, entry: '[4780]', confidence: 'high' },
    { ref: 2, entry: '4780', confidence: 'high' }]);          // an id of ANOTHER word
  assert.deepEqual(r[0], { id: 'a1', entry_id: '4780', confidence: 'high' });
  assert.equal((r[1] as any).error, 'entry_not_in_list:4780');
});

test('a missing answer is an error; an unknown confidence counts as low', () => {
  const r = parseAnswers([sette, vare], [{ ref: 2, entry: '5357', confidence: 'sure' }]);
  assert.deepEqual(r[0], { id: 'a1', error: 'no_answer' });
  assert.deepEqual(r[1], { id: 'a2', entry_id: '5357', confidence: 'low' });
});
