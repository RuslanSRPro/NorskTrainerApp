// C-1123-42: Wiktionary sense numbering is an ordered basis - the first ordinary sense is the default main sense
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { basisSenses, defaultMainSense, mainSenseJustification } from '../ai-enrichment-worker/pos-sense-guard.ts';

const source = (text: string) => ({ lemma: 'meddele', pos: 'verb', basis_source: 'Wiktionary', sources: { Wiktionary: text } });

test('meddele: Wiktionary senses ordered by number, sense 1 is the default main sense', () => {
  const s = source('sense wiktionary:verb:2: to impart | sense wiktionary:verb:1: to inform, notify | sense wiktionary:verb:4 [archaic]: to share');
  const b = basisSenses(s);
  assert.equal(b.kind, 'ordered');
  assert.deepEqual(b.senses.map((x) => x.ref), ['wiktionary:verb:1', 'wiktionary:verb:2', 'wiktionary:verb:4']);
  assert.equal(defaultMainSense(s), 'wiktionary:verb:1');
  assert.equal(mainSenseJustification(s, { sense_ref: 'wiktionary:verb:1' }), 'first_ordinary_sense');
  assert.equal(mainSenseJustification(s, { sense_ref: 'wiktionary:verb:2' }), null);
});

test('a restrictive first sense is skipped', () => {
  const s = source('sense wiktionary:adjective:1 [dialect]: x | sense wiktionary:adjective:2: content, satisfied');
  assert.equal(defaultMainSense(s), 'wiktionary:adjective:2');
});

test('several NAOB articles stay unordered', () => {
  const s = { basis_source: 'NAOB', sources: { NAOB: 'NAOB a_1 (x) sense 1: a | NAOB a_2 (y) sense 2: b' } };
  assert.equal(basisSenses(s).kind, 'unordered');
});
