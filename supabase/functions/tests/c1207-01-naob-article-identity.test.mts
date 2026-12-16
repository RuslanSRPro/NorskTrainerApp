// C-1207-01 (decided 07.12.2026): NAOB renumbers homograph articles; an address with a number is not a lasting identifier.
//   node --experimental-transform-types --test supabase/functions/tests/c1207-01-naob-article-identity.test.mts
// Fixtures: the NAOB pages saved on 07.12.2026 (export 1006): fare_2 (now the noun), egg_2, blå_2, tyv.
import test from 'node:test';
import assert from 'node:assert/strict';
import { register } from 'node:module';
import { readFileSync } from 'node:fs';

register('data:text/javascript,' + encodeURIComponent(`
export async function resolve(specifier, context, next) {
  if (specifier.startsWith('https://esm.sh/')) {
    return { url: 'data:text/javascript,export const createClient=()=>{throw new Error("stub")}', shortCircuit: true };
  }
  return next(specifier, context);
}`));

const id = await import('../_shared/naob-article-identity.ts');
const { referenceLink } = await import('../naob-synonym-extractor/reference-link.ts');
const worker = await import('../naob-forms-worker/index.ts');

const page = (name: string) => readFileSync(new URL(`./c1207-01/${name}`, import.meta.url), 'utf8');
const FARE_2 = page('naob_fare_2.html');
const EGG_2 = page('naob_egg_2.html');
const TYV = page('naob_tyv.html');
const src = (rel: string) => readFileSync(new URL(rel, import.meta.url), 'utf8').replace(/\r\n/g, '\n');

// ---------------------------------------------------------------- identity of a page
test('identity of a saved page: headword, part of speech, own definitions, anchors', () => {
  const fare = id.naobIdentityOf(FARE_2)!;
  assert.equal(fare.headword, 'fare');
  assert.deepEqual(fare.pos_bases, ['noun']);
  assert.ok(fare.definitions.some((d: string) => d.startsWith('mulighet, sannsynlighet for at noe ondt')));
  assert.ok(fare.anchors.length >= 5);
  assert.equal(id.naobIdentityOf('<html>no article</html>'), null);
});

// ---------------------------------------------------------------- the three answers
test('proven contradiction: the verb fare under fare_2 is now the noun -> identity_incompatible', () => {
  const r = id.compareNaobIdentity({ headword: 'fare', pos_bases: ['verb'] }, id.naobIdentityOf(FARE_2));
  assert.equal(r.verdict, 'identity_incompatible');
  assert.deepEqual(r.reasons, ['part_of_speech_differs']);
  assert.equal(id.compareNaobIdentity({ headword: 'egg' }, id.naobIdentityOf(FARE_2)).verdict, 'identity_incompatible');
});

test('an article changed by an editor stays its own: anchors and part of the text changed, one definition kept', () => {
  const before = id.naobIdentityOf(EGG_2)!;
  const edited = EGG_2
    .replace(/\bid="(\d{4,})"/g, (_m: string, n: string) => `id="9${n}"`)          // every anchor renumbered
    .replace('spiss, skarp kant av en stein', 'skarp kant av stein eller fjell');  // one definition rewritten
  const r = id.compareNaobIdentity({ headword: before.headword, pos_bases: before.pos_bases,
    definitions: before.definitions, anchors: before.anchors }, id.naobIdentityOf(edited));
  assert.equal(r.verdict, 'article_updated');
  assert.ok(r.reasons.includes('own_definition_kept'));
  assert.ok(!r.reasons.includes('own_anchor_kept'));
});

test('anchors gone and every definition edited, nothing contradicted -> identity_undetermined (not another article)', () => {
  const before = id.naobIdentityOf(TYV)!;
  const r = id.compareNaobIdentity({ headword: 'tyv', pos_bases: ['noun'], definitions: ['en helt annen forklaring her'],
    anchors: ['1'] }, id.naobIdentityOf(TYV));
  assert.equal(r.verdict, 'identity_undetermined');
  assert.ok(r.reasons.includes('own_signs_not_found'));
  assert.equal(id.compareNaobIdentity(null, before).verdict, 'identity_undetermined');
  assert.equal(id.compareNaobIdentity({ headword: 'tyv' }, null).verdict, 'identity_undetermined');
  // a stored R9 definition ("a | b") is split into its own definitions
  assert.equal(id.compareNaobIdentity({ headword: 'tyv', definition: 'noe annet | ' + before.definitions[1] }, before).verdict,
    'article_updated');
});

test('candidates: exactly one keeps the identity -> unique; several -> ambiguous; none -> none (no first candidate)', () => {
  const egg = id.naobIdentityOf(EGG_2)!;
  const other = { ...egg, definitions: ['noe helt annet enn egg'], anchors: ['1'] };
  const stored = { headword: 'egg', pos_bases: ['noun'], definitions: [egg.definitions[0]] };
  const one = id.resolveNaobArticle(stored, [{ slug: 'egg_1', identity: other }, { slug: 'egg_2', identity: egg }]);
  assert.equal(one.status, 'unique');
  assert.equal((one as any).slug, 'egg_2');
  assert.equal(id.resolveNaobArticle(stored, [{ slug: 'egg_2', identity: egg }, { slug: 'egg_3', identity: egg }]).status, 'ambiguous');
  assert.equal(id.resolveNaobArticle(stored, [{ slug: 'egg_1', identity: other }]).status, 'none');
});

// ---------------------------------------------------------------- references keep their link
test('a «se X» reference keeps the numbered article and the anchor of its link', () => {
  assert.deepEqual(referenceLink(' se <span><a href="/ordbok/ane_1#53285175">ane</a></span> '), { slug: 'ane_1', anchor: '53285175' });
  assert.deepEqual(referenceLink('se <a href="/ordbok/l%C3%B8pe#53368201">løpe</a>'), { slug: 'løpe', anchor: '53368201' });
  assert.deepEqual(referenceLink('se <a href="/ordbok/odd_1">odd</a>'), { slug: 'odd_1', anchor: null });
  assert.deepEqual(referenceLink('se ane'), { slug: null, anchor: null });
  const extractor = src('../naob-synonym-extractor/index.ts');
  assert.match(extractor, /reference_slug: g\.reference_slug/);
  assert.match(extractor, /d10_publish_naob_glosses_v2/);
  assert.match(extractor, /p_identity: naobIdentityOf\(article\.html\)/);
});

// ---------------------------------------------------------------- candidates of an expression page
test('expression pages: every homograph address from _1 on; the synonym chain does not pick by fetch time', () => {
  const batch = src('../naob-expression-batch-worker/index.ts');
  assert.match(batch, /NAOB_HOMOGRAPH_SUFFIXES = \['', '_1', '_2', '_3', '_4'\]/);
  const chain = src('../job-enrichment-batch-worker/index.ts');
  const body = chain.slice(chain.indexOf('async function enqueueNaobSynonymsEnrichment('),
    chain.indexOf('// Lexeme translation (Lexin)'));
  assert.ok(body.length > 500);
  assert.doesNotMatch(body, /order\('fetched_at'/);
  assert.match(chain, /const suffixes = \['', '_1', '_2', '_3', '_4'\]/);
  const proof = src('../lexical-worker/naob-expression-proof.ts');
  assert.doesNotMatch(proof, /if \(!slugs\.size\) for \(const parent of expressionParentQueries/);
  assert.match(proof, /\n  for \(const parent of expressionParentQueries\(expression\)\) \{/);
});

// ---------------------------------------------------------------- R9: the key test
type Row = Record<string, any>;
function fakeDb(rpcImpl: (name: string, args: any) => any) {
  const calls: Array<{ name: string; args: any }> = [];
  const from = (_t: string) => {
    const q: any = { select: () => q, eq: () => q, in: () => q,
      then: (res: any, rej: any) => Promise.resolve({ data: [], count: 0, error: null }).then(res, rej) };
    return q;
  };
  return { calls, client: { from, rpc: async (name: string, args: any) => { calls.push({ name, args }); return rpcImpl(name, args); } } as any };
}
// another noun «fare» with its own meanings and anchors (built from the tyv page: only the headword changed)
const NEIGHBOUR = TYV.replace(/(class="oppslagsord"[^>]*>)tyv</g, '$1fare<');
function search(entries: Array<[string, string]>) {
  return entries.map(([slug, pos]) => `<li><h3><a class="page_wordLink__x" href="/ordbok/${slug}">fare</a></h3>` +
    `<div class="page_shortHtml__x"><div class="shortform"><span class="ordklasse-shortform">${pos}</span></div></div></li>`).join('') +
    '<p>Viser treff 1 til ' + entries.length + ' av ' + entries.length + ' totalt</p>';
}
function site(pages: Record<string, string>) {
  return async (url: string) => {
    const u = new URL(url);
    const body = pages[decodeURIComponent(u.pathname) + u.search] ?? pages[decodeURIComponent(u.pathname)];
    return body === undefined ? new Response('nf', { status: 404 }) : new Response(body, { status: 200 });
  };
}
const OWN = id.naobIdentityOf(FARE_2)!;

test('KEY: another article now under the old address -> the own article is found again, card id kept, no neighbour data', async () => {
  // the main card was bound to fare_2 (its own meaning stored); NAOB moved that article to fare_3 and put another noun at fare_2
  const pages = { '/søk?q=fare': search([['fare_2', 'substantiv'], ['fare_3', 'substantiv']]),
    '/ordbok/fare_2': NEIGHBOUR, '/ordbok/fare_3': FARE_2 };
  const db = fakeDb((name, args) => {
    if (name === 'd10_naob_homograph_decisions_v1') return { data: [{ slug: 'fare_2', decision: 'main_article', hgno: 2,
      card_lexeme_id: 'MAIN', definition: OWN.definitions.join(' | '), evidence: {} }], error: null };
    if (name === 'd10_rebind_naob_homographs_v1') return { data: { status: 'rebound', moves: args.p_moves.length }, error: null };
    if (name === 'd10_record_naob_homograph_v1') return { data: args.p_decision === 'main_article' ? 'MAIN' : args.p_decision === 'r9_card' ? 'NEW_CARD' : null, error: null };
    if (name === 'd10_publish_naob_forms_v1') return { data: 3, error: null };
    return { data: null, error: null };
  });
  const r = await worker.processSplit(db.client, { id: 'MAIN', lemma: 'fare', pos: 'noun' }, 'JOB', site(pages) as any);
  const rebind = db.calls.find((c) => c.name === 'd10_rebind_naob_homographs_v1');
  assert.ok(rebind, 'the decision is rebound');
  assert.deepEqual(rebind.args.p_moves.map((m: any) => [m.old_slug, m.new_slug]), [['fare_2', 'fare_3']]);
  assert.equal(rebind.args.p_moves[0].definition, OWN.definitions.join(' | '));
  // the main card stays the main card, now bound to fare_3; the neighbour at fare_2 never becomes the main card
  const rec = db.calls.filter((c) => c.name === 'd10_record_naob_homograph_v1').map((c) => [c.args.p_slug, c.args.p_decision]);
  assert.deepEqual(rec.find(([s]) => s === 'fare_3'), ['fare_3', 'main_article']);
  assert.notDeepEqual(rec.find(([s]) => s === 'fare_2'), ['fare_2', 'main_article']);
  const mainForms = db.calls.filter((c) => c.name === 'd10_publish_naob_forms_v1' && c.args.p_lexeme_id === 'MAIN');
  assert.deepEqual(mainForms.map((c) => c.args.p_evidence.naob_slugs[0]), ['fare_3']);
  assert.equal(r.status, 'naob_divided');
});

test('ambiguous candidates: nothing rebound, no new card, the division is held and listed as a problem', async () => {
  const pages = { '/søk?q=fare': search([['fare_2', 'substantiv'], ['fare_3', 'substantiv']]),
    '/ordbok/fare_2': FARE_2, '/ordbok/fare_3': FARE_2 };
  const db = fakeDb((name) => {
    if (name === 'd10_naob_homograph_decisions_v1') return { data: [{ slug: 'fare_4', decision: 'main_article', hgno: 4,
      card_lexeme_id: 'MAIN', definition: OWN.definitions.join(' | '), evidence: {} }], error: null };
    return { data: null, error: null };
  });
  const r = await worker.processSplit(db.client, { id: 'MAIN', lemma: 'fare', pos: 'noun' }, 'JOB', site(pages) as any);
  assert.equal(r.status, 'naob_identity_recheck');
  assert.ok(!db.calls.some((c) => c.name === 'd10_rebind_naob_homographs_v1'));
  assert.ok(!db.calls.some((c) => c.name === 'd10_record_naob_homograph_v1'));
  const problem = db.calls.find((c) => c.name === 'd10_record_naob_identity_recheck_v1');
  assert.deepEqual([problem.args.p_lexeme_id, problem.args.p_kind, problem.args.p_slug], ['MAIN', 'r9_decision', 'fare_4']);
  assert.equal(problem.args.p_detail.resolution, 'candidates_ambiguous');
});

test('two articles that swapped numbers are rebound together in one call', async () => {
  const pages = { '/søk?q=fare': search([['fare_2', 'substantiv'], ['fare_3', 'substantiv']]),
    '/ordbok/fare_2': NEIGHBOUR, '/ordbok/fare_3': FARE_2 };
  const neighbour = id.naobIdentityOf(NEIGHBOUR)!;
  const db = fakeDb((name, args) => {
    if (name === 'd10_naob_homograph_decisions_v1') return { data: [
      { slug: 'fare_2', decision: 'main_article', hgno: 2, card_lexeme_id: 'MAIN', definition: OWN.definitions.join(' | '), evidence: {} },
      { slug: 'fare_3', decision: 'r9_card', hgno: 3, card_lexeme_id: 'CARD_II', definition: neighbour.definitions.join(' | '), evidence: {} },
    ], error: null };
    if (name === 'd10_rebind_naob_homographs_v1') return { data: { status: 'rebound', moves: args.p_moves.length }, error: null };
    if (name === 'd10_record_naob_homograph_v1') return { data: args.p_decision === 'main_article' ? 'MAIN' : args.p_decision === 'r9_card' ? 'CARD_II' : null, error: null };
    return { data: null, error: null };
  });
  await worker.processSplit(db.client, { id: 'MAIN', lemma: 'fare', pos: 'noun' }, 'JOB', site(pages) as any);
  const rebinds = db.calls.filter((c) => c.name === 'd10_rebind_naob_homographs_v1');
  assert.equal(rebinds.length, 1);
  assert.deepEqual(rebinds[0].args.p_moves.map((m: any) => [m.old_slug, m.new_slug]).sort(), [['fare_2', 'fare_3'], ['fare_3', 'fare_2']]);
});

test('bound card: same headword and part of speech but its own definition is gone -> no forms from that page, problem', async () => {
  const db = fakeDb((name) => {
    if (name === 'd10_naob_card_binding_v1') return { data: [{ slug: 'fare_2', definition: 'en helt annen betydning av ordet' }], error: null };
    if (name === 'd10_publish_naob_forms_v1') return { data: 3, error: null };
    return { data: null, error: null };
  });
  const r = await worker.processLexeme(db.client, { id: 'CARD', lemma: 'fare', pos: 'noun' }, site({ '/ordbok/fare_2': FARE_2 }) as any);
  assert.equal(r.status, 'naob_bound_article_identity_undetermined');
  assert.ok(!db.calls.some((c) => c.name === 'd10_publish_naob_forms_v1'));
  assert.equal(db.calls.find((c) => c.name === 'd10_record_naob_identity_recheck_v1').args.p_kind, 'bound_forms');
});

// ---------------------------------------------------------------- modes and the AI context
test('reading never runs the identity search: read-word-preview and the app take no identity step', () => {
  const preview = src('../read-word-preview/preview.ts');
  assert.doesNotMatch(preview, /reconcileNaobDecisions|d10_rebind_naob_homographs_v1|naob-article-identity/);
  const ai = src('../ai-enrichment-worker/index.ts');
  assert.doesNotMatch(ai, /reconcileNaobDecisions|d10_rebind_naob_homographs_v1/);
});

// ---------------------------------------------------------------- C-1207-01b
test('generation reads NAOB glosses only through the current-publication filter (no stale_at-only read)', () => {
  const ai = src('../ai-enrichment-worker/index.ts');
  const region = ai.slice(ai.indexOf('let naobSynonymRoots'), ai.indexOf('let ordbokeneOwnRecords'));
  assert.ok(region.length > 1000);
  assert.doesNotMatch(region, /from\('naob_expression_glosses'\)/);
  // C-1207-19: the reads go through d10_basis_read_v1 (rows + fingerprint); its naob_glosses / naob_gloss_ids kinds keep
  // the current-publication filter of d10_naob_current_glosses_v1 / d10_naob_current_gloss_ids_v1
  assert.match(region, /read\('naob_glosses', \{ lemmas, slugs, gloss_type: type, with_link: withLink, limit, \.\.\.\(anchors \? \{ anchors \} : \{\}\) \}/);
  assert.match(region, /read\('naob_gloss_ids', \{ ids: synGlossIds \}/);
  const sql = src('../../migrations/20261210100000_d10_c1207_19_guarded_publication_v1.sql');
  const glossKind = sql.slice(sql.indexOf("p_kind = 'naob_glosses'"), sql.indexOf("p_kind = 'synonym_hints'"));
  assert.equal((glossKind.match(/p\.source_html_sha256 IS DISTINCT FROM g\.source_html_sha256/g) ?? []).length, 2);
  assert.match(glossKind, /g\.stale_at IS NULL/);
  const proof = src('../lexical-worker/naob-expression-proof.ts');
  assert.match(proof, /naobHeadWordAnswer\(db, parent, job\.created_at, parentSearch\)/);
  assert.match(proof, /if \(records\.length\) await supersedeMovedExpressionRows\(db, expression, records\)/);
});

test('an undecided article that keeps a known article\'s identity is not a new card: the division is held', async () => {
  const pages = { '/søk?q=fare': search([['fare_2', 'substantiv'], ['fare_3', 'substantiv']]),
    '/ordbok/fare_2': FARE_2, '/ordbok/fare_3': FARE_2 };
  const db = fakeDb((name) => {
    if (name === 'd10_naob_homograph_decisions_v1') return { data: [{ slug: 'fare_3', decision: 'main_article', hgno: 3,
      card_lexeme_id: 'MAIN', definition: OWN.definitions.join(' | '), evidence: {} }], error: null };
    return { data: null, error: null };
  });
  const r = await worker.processSplit(db.client, { id: 'MAIN', lemma: 'fare', pos: 'noun' }, 'JOB', site(pages) as any);
  assert.equal(r.status, 'naob_identity_recheck');
  assert.ok(!db.calls.some((c) => c.name === 'd10_record_naob_homograph_v1'));
  const problem = db.calls.find((c) => c.name === 'd10_record_naob_identity_recheck_v1');
  assert.deepEqual([problem.args.p_slug, problem.args.p_detail.resolution, problem.args.p_detail.known_decision_slug],
    ['fare_2', 'undecided_article_matches_known', 'fare_3']);
});

test('C-1207-01c: head word articles of any part of speech (content words first); spellings of the expression count', () => {
  const proof = src('../lexical-worker/naob-expression-proof.ts');
  assert.doesNotMatch(proof, /e\.headword===parent&&\['verb','adjektiv'\]/);
  assert.match(proof, /const own = answer\.entries\.filter\(e => e\.headword === parent\);/);
  const ai = src('../ai-enrichment-worker/index.ts');
  assert.match(ai, /sameNaobExpression\(target\.expression_lemma, data\.lemma\)/);
  assert.match(ai, /currentGlosses\(null, proofSlugs, 'direct', false, 300\)/);
});

// ---------------------------------------------------------------- C-1207-04 (review of the chain)
test('C-1207-04: a bound card with nothing of its own stored gets no new forms; the question stays open', async () => {
  const db = fakeDb((name) => {
    if (name === 'd10_naob_card_binding_v1') return { data: [{ slug: 'fare_2', definition: null }], error: null };
    if (name === 'd10_publish_naob_forms_v1') return { data: 3, error: null };
    return { data: null, error: null };
  });
  const r = await worker.processLexeme(db.client, { id: 'CARD', lemma: 'fare', pos: 'noun' }, site({ '/ordbok/fare_2': FARE_2 }) as any);
  assert.equal(r.status, 'naob_bound_article_identity_undetermined');
  assert.ok(!db.calls.some((c) => c.name === 'd10_publish_naob_forms_v1'));
  assert.ok(!db.calls.some((c) => c.name === 'd10_close_naob_identity_recheck_v1'));
  assert.equal(db.calls.find((c) => c.name === 'd10_record_naob_identity_recheck_v1').args.p_detail.reasons.includes('no_own_signs_stored'), true);
});

test('C-1207-04: an R9 decision with nothing of its own stored holds the division (no new card, no decision)', async () => {
  const pages = { '/søk?q=fare': search([['fare_2', 'substantiv']]), '/ordbok/fare_2': FARE_2 };
  const db = fakeDb((name) => {
    if (name === 'd10_naob_homograph_decisions_v1') return { data: [{ slug: 'fare_2', decision: 'main_article', hgno: 2,
      card_lexeme_id: 'MAIN', definition: null, evidence: {} }], error: null };
    return { data: null, error: null };
  });
  const r = await worker.processSplit(db.client, { id: 'MAIN', lemma: 'fare', pos: 'noun' }, 'JOB', site(pages) as any);
  assert.equal(r.status, 'naob_identity_recheck');
  assert.ok(!db.calls.some((c) => c.name === 'd10_record_naob_homograph_v1'));
  assert.ok(!db.calls.some((c) => c.name === 'd10_close_naob_identity_recheck_v1'));
});
