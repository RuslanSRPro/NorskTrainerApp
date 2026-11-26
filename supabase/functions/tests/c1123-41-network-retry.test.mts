// C-1123-41: a transport failure of a source request is retried, not recorded as permanent
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { isResidueRetryable } from '../_shared/d10-enrichment-residue-policy.ts';

test('connection closed while fetching an Ordbokene article -> retry', () => {
  const data = [{ kind: 'lexeme', lemma: 'meddele', error: 'error sending request from 10.32.98.147:52348 for https://ord.uib.no/bm/article/37507.json (129.177.6.158:443): client error (SendRequest): connection closed before message completed' }];
  assert.equal(isResidueRetryable(200, data), true);
  assert.equal(isResidueRetryable(200, { error: 'tcp connect error: Connection refused' }), true);
});

test('a real refusal stays permanent', () => {
  assert.equal(isResidueRetryable(200, { error: 'AI_MAIN_SENSE_UNDETERMINED' }), false);
  assert.equal(isResidueRetryable(400, { error: 'LEXEME_IDS_1_8_REQUIRED' }), false);
});
