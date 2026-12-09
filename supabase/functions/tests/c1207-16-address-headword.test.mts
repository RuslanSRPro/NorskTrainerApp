// C-1207-16: the headword of a NAOB address «(for)» / «(for)_3» is «for» (query 1071 B: three expressions got a false
// AI_BASIS_LOST article_headword_differs). Only a pair of parentheses around the whole address base is removed; the
// address of the source is not changed, and explanations keep their brackets.
// Run: node --experimental-transform-types --test supabase/functions/tests/c1207-16-address-headword.test.mts
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { addressHeadword, basisContinuity, comparableExplanation, currentFactKey } from '../ai-enrichment-worker/retire-policy.ts';

test('address headword: homograph number and a whole-base parenthesis pair only', () => {
  assert.equal(addressHeadword('(for)'), 'for');
  assert.equal(addressHeadword('(for)_3'), 'for');
  assert.equal(addressHeadword('fare_1'), 'fare');
  assert.equal(addressHeadword('stedet'), 'stedet');
  assert.equal(addressHeadword('(for)ut'), '(for)ut', 'not a whole-base pair: unchanged');
  assert.equal(addressHeadword('for (seg)'), 'for (seg)');
  assert.equal(comparableExplanation('[religiøst] (for) å gå'), '[religiøst] (for) å gå', 'explanations keep their brackets');
});

test('the content path accepts «(for)_3» against the article «for»; the evidence keeps the address as it is', () => {
  const gloss = { provider: 'NAOB', slug: '(for)_3', anchor_id: '777' };
  const ctx = JSON.stringify({ basis: 'expression', definitions: ['før, tidligere'], sources: [gloss] });
  const ev = { review: { reviewed_at: '2026-11-20T10:00:00Z', approved_proposal: { context: JSON.parse(ctx), answer: {} } } };
  const facts: any = { [currentFactKey('(for)_3')]: { identity: { headword: 'for', pos_bases: ['adverb'], anchors: ['777'] }, sha: 's', native_anchors: ['777'] } };
  const r = basisContinuity(ev, ctx, facts);
  assert.equal(r.mode, 'content');
  assert.equal((r.evidence.old as any).slug, '(for)_3');
});
