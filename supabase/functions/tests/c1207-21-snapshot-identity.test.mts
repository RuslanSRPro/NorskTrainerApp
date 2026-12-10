// C-1207-21: the NAOB article identity "at the approval" must be the snapshot the review saw. An old identity without the
// approved node is no evidence (som et tent lys, lys_3: the noun approved at 11:34, the same snapshot re-fetched at 12:25,
// the lookup took the 8 Dec adjective without the node -> a false article_conflict); a real substitution (the node in
// both identities, another part of speech or headword) is still article_conflict; new approvals carry the reviewed
// snapshot (basis_snapshots) and it is asked for exactly.
// Run: node --experimental-transform-types --test supabase/functions/tests/c1207-21-snapshot-identity.test.mts
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { expressionContext } from '../ai-enrichment-worker/expression-quality.ts';
import { basisContinuity, basisFactRequests, currentFactKey, oldFactKey, reviewedSnapshotSha } from '../ai-enrichment-worker/retire-policy.ts';

const TEXT = 'rett i ryggen og konsentrert, spent og ivrig';
const AT = '2026-12-10T11:34:18.418Z';
const NODE = '62078163';
const gloss = (slug: string) => ({ naob_slug: slug, anchor_id: NODE, expression_lemma: 'som et tent lys', gloss_type: 'direct',
  gloss_text: TEXT, context_label: null });
const ctx = (slugs: string[]) => expressionContext({ id: 'a7a3374e-ad75-4385-bbeb-03b445dc8c4e', lemma: 'som et tent lys',
  verification_evidence: { NAOB: { status: 'done', whole_unit_match: true, registered_entry: false } },
  raw_sources: { source: 'NAOB', source_type: 'uttrykk', glosses: [] }, naob_reference_glosses: slugs.map(gloss) });
const evidenceOf = (context: string, extra: Record<string, unknown> = {}) => ({ review: { reviewed_at: AT,
  approved_proposal: { context: JSON.parse(context), answer: {} } }, ...extra });
const id = (headword: string, pos: string[], anchors: string[]) => ({ headword, pos_bases: pos, anchors, definitions: [] });
const nounToday = { identity: id('lys', ['noun'], [NODE, '52978682']), sha: '8c7850cdeec0', native_anchors: [NODE, '52978682'] };
const approved = ctx(['lys_3']);
const today = ctx(['lys_3', 'lyset']);
const todayFacts = { [currentFactKey('lys_3')]: nounToday, [currentFactKey('lyset')]: { ...nounToday, sha: 'e709280bc2e8' } };

test('som et tent lys (1107): the old identity is the 8 Dec adjective WITHOUT the node -> not evidence, content path proves it', () => {
  const facts: any = { ...todayFacts, [oldFactKey('lys_3', AT)]: { identity: id('lys', ['adjective'], ['1', '2']), sha: 'bc40e90c50b4' } };
  const r = basisContinuity(evidenceOf(approved), today, facts);
  assert.equal(r.lost, false, JSON.stringify(r));
  assert.equal(r.mode, 'content');
  assert.equal(r.evidence.old_identity, 'not_the_approved_snapshot');
});

test('an old identity without the node AND with another headword is no evidence either (no article_headword_differs)', () => {
  const facts: any = { ...todayFacts, [oldFactKey('lys_3', AT)]: { identity: id('lyse', ['verb'], ['9']), sha: 'x' } };
  const r = basisContinuity(evidenceOf(approved), today, facts);
  assert.deepEqual([r.lost, r.mode, r.reason], [false, 'content', null], JSON.stringify(r));
});

test('a real substitution: the node in BOTH identities, another part of speech -> still article_conflict', () => {
  const facts: any = { ...todayFacts, [oldFactKey('lys_3', AT)]: { identity: id('lys', ['adjective'], [NODE]), sha: 'old' } };
  assert.equal(basisContinuity(evidenceOf(approved), today, facts).reason, 'article_conflict');
});

test('the same article recorded with the node -> identity path (unchanged)', () => {
  const facts: any = { ...todayFacts, [oldFactKey('lys_3', AT)]: { identity: id('lys', ['noun'], [NODE]), sha: '8c7850cdeec0' } };
  assert.equal(basisContinuity(evidenceOf(approved), today, facts).mode, 'identity');
});

test('a new approval carries the reviewed snapshot: the old fact is asked for by its sha', () => {
  const ev = evidenceOf(approved, { basis_snapshots: [{ provider: 'NAOB', slug: 'lys_3', source_html_sha256: '8c7850cdeec0full',
    source_fetched_at: '2026-12-10T11:31:00Z' }] });
  assert.equal(reviewedSnapshotSha(ev, 'lys_3'), '8c7850cdeec0full');
  assert.equal(reviewedSnapshotSha(ev, 'lyset'), null);
  const req = basisFactRequests([{ evidence: ev }], today);
  assert.deepEqual(req.find((x) => x.k === oldFactKey('lys_3', AT)), { k: oldFactKey('lys_3', AT), slug: 'lys_3', at: AT, sha: '8c7850cdeec0full' });
  const plain = basisFactRequests([{ evidence: evidenceOf(approved) }], today);
  assert.equal(plain.find((x) => x.k === oldFactKey('lys_3', AT))?.sha, undefined, 'older approvals: by time');
});
