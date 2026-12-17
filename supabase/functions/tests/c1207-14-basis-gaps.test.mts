// C-1207-14 (decided 08.12.2026): the three gaps found in C-1207-13 (d3c0db6) and the publications without a recorded
// identity (query 1068):
//  1. every kept pair is checked against ITS sense (not only sense_refs[0]);
//  2. two addressed senses with the same explanation are two candidates (ambiguous); technical repeats of one record once;
//  3. the NAOB identity path needs complete identities (headword + part of speech) that agree explicitly;
//  4. a current publication without a recorded identity: derived from the cached page of exactly that publication.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test supabase/functions/tests/c1207-14-basis-gaps.test.mts
import { leased } from './helpers/ai-leases.mts';   // C-1217-14
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { basisReadFromTables } from './helpers/basis-read-from-tables.mts';   // C-1207-19 stage B
import { readFileSync } from 'node:fs';
import { expressionContext } from '../ai-enrichment-worker/expression-quality.ts';
import { basisContinuity, basisContinuityOf, currentFactKey, oldFactKey } from '../ai-enrichment-worker/retire-policy.ts';
(globalThis as any).fetch = () => Promise.reject(new Error('network call is forbidden in this test'));
const W = await import('../ai-enrichment-worker/index.ts');

const AT = '2026-12-07T20:12:00.000Z';
const gloss = (slug: string, anchor: string | null, text: string, label: string | null = null) => ({ naob_slug: slug,
  anchor_id: anchor, expression_lemma: 'fare feil', gloss_type: 'direct', gloss_text: text, context_label: label });
const ctx = (glosses: unknown[]) => expressionContext({ id: '7a1081ef-f2fd-4ac1-b409-bb8d4312d319', lemma: 'fare feil',
  verification_evidence: { NAOB: { status: 'done', whole_unit_match: true, registered_entry: false } },
  raw_sources: { source: 'NAOB', source_type: 'uttrykk', glosses: [] }, naob_reference_glosses: glosses });
const evidenceOf = (context: string, senseRefs?: string[], at: string | null = AT) => ({ review: { ...(at ? { reviewed_at: at } : {}),
  approved_proposal: { context: JSON.parse(context), answer: senseRefs ? { sense_refs: senseRefs } : {} } } });
const verb = (anchors: string[]) => ({ headword: 'fare', pos_bases: ['verb'], anchors, definitions: [] });
const A = 'komme på avveie', B = 'gå seg vill';

test('1: two kept pairs - the second sense gone -> lost (each pair is checked against its own sense)', () => {
  const two = ctx([gloss('fare_1', '1001', A), gloss('fare_1', '1002', B, 'overført')]);
  const refs = JSON.parse(two).senses.map((s: any) => s.ref);
  const facts: any = { [oldFactKey('fare_1', AT)]: { identity: verb(['1001', '1002']), sha: 'o' },
    [currentFactKey('fare_2')]: { identity: verb(['1001']), sha: 'c', native_anchors: ['1001'] } };
  const ev = evidenceOf(two, refs);
  const rows = [{ evidence: ev, translation_rank: 1 }, { evidence: ev, translation_rank: 2 }];
  const today = ctx([gloss('fare_2', '1001', A)]);
  const r = basisContinuityOf({ selectedContext: today }, rows, facts);
  assert.deepEqual([r?.lost, r?.reason], [true, 'other_source']);
  // both senses present -> proven
  const both = ctx([gloss('fare_2', '1001', A), gloss('fare_2', '1002', B, 'overført')]);
  const f2 = { ...facts, [currentFactKey('fare_2')]: { identity: verb(['1001', '1002']), sha: 'c', native_anchors: ['1001', '1002'] } };
  assert.equal(basisContinuityOf({ selectedContext: both }, rows, f2)?.lost, false);
  // a row whose own evidence names its sense is checked against that sense
  assert.equal(basisContinuity({ ...ev, sense_ref: refs[1] }, today, facts).reason, 'other_source');
  // a second row without a rank and two named senses: not determinable
  assert.equal(basisContinuity(ev, today, facts).reason, 'selected_sense_unaddressed');
});

const obSenses = (article: string, defs: string[]) => JSON.stringify({ basis: 'expression', definitions: [...new Set(defs)],
  sources: [{ provider: 'Ordbokene', dictionary: 'bm', article_id: article }],
  senses: defs.map((d, i) => ({ ref: `ordbokene:${article}:${i}`, source: 'Ordbokene', definition: d,
    address: { provider: 'Ordbokene', dictionary: 'bm', article_id: article, position: i + 1 } })) });

test('2: Ordbøkene - two addressed senses with the same explanation -> ambiguous; repeats of one record -> one', () => {
  const before = evidenceOf(obSenses('9', ['første betydning', 'andre betydning']), ['ordbokene:9:0']);
  assert.equal(basisContinuity(before, obSenses('9', ['første betydning', 'første betydning'])).reason, 'ambiguous_candidates');
  // one explanation of the context with two source records of the same article (snapshot + extracted record): one sense
  const single = JSON.stringify({ basis: 'expression', definitions: ['første betydning'], sources: [
    { provider: 'Ordbokene', dictionary: 'bm', article_id: '9' },
    { provider: 'Ordbokene', dictionary: 'bm', article_id: '9', parent_article_id: '7', candidate_id: 'x' }] });
  assert.equal(basisContinuity(before, single).mode, 'content');
  // the same text in two hints with their own positions -> two candidates
  const hints = JSON.stringify({ basis: 'expression', definitions: ['NAOB sin forklaring'], sources: [{ provider: 'NAOB', slug: 'x_1', anchor_id: '1' }],
    hint_definitions: [1, 2].map((position) => ({ provider: 'Ordbokene', definition: 'første betydning',
      address: { provider: 'Ordbokene', dictionary: 'bm', article_id: '9', position } })) });
  assert.equal(basisContinuity(before, hints).reason, 'ambiguous_candidates');
});

test('3: NAOB identities without headword / part of speech never prove the article', () => {
  const old = ctx([gloss('fare_1', '58063553', A)]);
  const bare = (anchors: string[]) => ({ anchors, definitions: [] });
  const facts: any = { [oldFactKey('fare_1', AT)]: { identity: bare(['58063553']), sha: 'o' },
    [currentFactKey('fare_2')]: { identity: bare(['58063553']), sha: 'c', native_anchors: ['58063553'] } };
  const changed = ctx([gloss('fare_2', '58063553', 'avvike fra troen')]);
  // incomplete identities: no identity path; the content path needs today's headword -> not proven
  assert.equal(basisContinuity(evidenceOf(old), changed, facts).reason, 'article_headword_differs');
  // headword without part of speech: still incomplete -> content path -> the changed text is not proven
  const noPos: any = { [oldFactKey('fare_1', AT)]: { identity: { headword: 'fare', anchors: ['58063553'] }, sha: 'o' },
    [currentFactKey('fare_2')]: { identity: { headword: 'fare', anchors: ['58063553'] }, sha: 'c', native_anchors: ['58063553'] } };
  assert.equal(basisContinuity(evidenceOf(old), changed, noPos).reason, 'explanation_differs');
  assert.equal(basisContinuity(evidenceOf(old), ctx([gloss('fare_2', '58063553', A)]), noPos).mode, 'content');
  // complete and agreeing identities: the identity path (a new wording allowed)
  const full: any = { [oldFactKey('fare_1', AT)]: { identity: verb(['58063553']), sha: 'o' },
    [currentFactKey('fare_2')]: { identity: verb(['58063553']), sha: 'c', native_anchors: ['58063553'] } };
  const r = basisContinuity(evidenceOf(old), changed, full);
  assert.equal(r.mode, 'identity');
  assert.deepEqual(r.evidence.checks, ['headword', 'part_of_speech', 'node_in_both_identities', 'native_node']);
  // the old identity names the node, today's complete identity another headword -> conflict
  const other: any = { ...full, [currentFactKey('fare_2')]: { identity: { ...verb(['58063553']), headword: 'far' }, sha: 'c', native_anchors: ['58063553'] } };
  assert.equal(basisContinuity(evidenceOf(old), changed, other).reason, 'article_conflict');
});

test('4: a publication without a recorded identity - derived from its cached page; the page is not kept', () => {
  const html = readFileSync(new URL('./c1207-01/naob_fare_2.html', import.meta.url), 'utf8');
  const out = W.withSnapshotIdentities({ 'cur|fare_2': { sha: 's', native_anchors: ['1'], cache_html: html } as any,
    'cur|x_1': { sha: 't', native_anchors: [], cache_html: '<html>no article</html>' } as any,
    'cur|y_1': { sha: 'u', identity: verb(['1']), native_anchors: ['1'] } });
  assert.equal(out['cur|fare_2']?.identity_source, 'cache_snapshot');
  assert.equal(out['cur|fare_2']?.identity?.headword, 'fare');
  assert.deepEqual(out['cur|fare_2']?.identity?.pos_bases, ['noun']);
  assert.equal((out['cur|fare_2'] as any).cache_html, undefined);
  assert.equal(out['cur|x_1']?.identity, undefined, 'an unparsable page gives no identity');
  assert.equal(out['cur|y_1']?.identity_source, 'recorded');
});

test('4b: G7 with a publication without a recorded identity: the node is verified from its snapshot, the review is asked', async () => {
  const html = readFileSync(new URL('./c1207-01/naob_fare_2.html', import.meta.url), 'utf8');
  const { naobIdentityOf } = await import('../_shared/naob-article-identity.ts');
  const anchor = naobIdentityOf(html)!.anchors[0];
  const text = 'mulig skade';
  const oldContext = { basis: 'expression', definitions: [text], sources: [{ provider: 'NAOB', slug: 'fare_2', anchor_id: anchor }] };
  const oldEvidence = { review: { reviewed_at: '2026-11-20T10:00:00.000Z', approved_proposal: { context: oldContext, answer: {} } } };
  const today = JSON.stringify({ ...oldContext, expression_id: 'e1', lemma: 'i fare', pos: 'expression', examples: [], translation_constraints: [] });
  const row = (lang: string) => ({ id: `r-${lang}`, language_code: lang, translation: lang === 'uk' ? 'у небезпеці' : 'in danger',
    source: 'ai_fallback', translation_type: 'expression_primary', translation_rank: 1, enrichment_evidence: oldEvidence });
  const q: any = (table: string) => { const b: any = { select: () => b, eq: () => b, in: () => b, limit: () => b, order: () => b,
    then: (res: any) => res({ data: table === 'entity_translations' ? [row('uk'), row('en')] : [], error: null }) };
    for (const m of ['insert', 'update', 'upsert', 'delete']) b[m] = () => b; return b; };
  const client: any = { from: q, rpc: async (name: string, args: any) => name === 'd10_basis_read_v1' ? basisReadFromTables(q, args) : ({ data: name === 'd10_naob_basis_identity_v1'
    ? { 'cur|fare_2': { sha: 's', native_anchors: [anchor], cache_html: html } } : null, error: null }) };
  const asked: string[] = [];
  (globalThis as any).fetch = async (u: any) => { asked.push(String(u)); return new Response('stop', { status: 500 }); };
  (globalThis as any).Deno.env.get = (k: string) => ({ OPENAI_API_KEY: 'k' } as Record<string, string>)[k];
  const c: any = { kind: 'expression', id: 'e1', lemma: 'i fare', pos: 'expression', revalidateAi: true, diagnoseOnly: false, selectedContext: today };
  const errors: any[] = [];
  try {
    await leased(W.reviewExistingTranslations)(client, [{ candidate: c, missing: ['translation_ua', 'translation_en'], needsReview: [], existingEnglishTranslation: null }] as any,
      [], errors, { store: {} as any, claimToken: 't', deadlineAt: Date.now() + 60000, dryRun: true });
  } finally { (globalThis as any).fetch = () => Promise.reject(new Error('network call is forbidden in this test')); }
  assert.ok(!errors.some((e) => /AI_BASIS/.test(String(e.error))), JSON.stringify(errors).slice(0, 300));
  assert.equal(c.basisContinuity?.mode, 'content');
  assert.equal((c.basisContinuity?.evidence.today as any).identity_source, 'cache_snapshot');
  assert.ok(asked.length > 0, 'the review was asked');
});
