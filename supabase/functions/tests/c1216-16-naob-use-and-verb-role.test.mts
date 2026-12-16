// C-1216-16 / M329, M330 (audit 08ac6ffb): the target of a NAOB link is its node, not its number; the leading verb of an expression
// with a noun root has its forms; NAOB's own examples at the node reach the models with their meaning.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test <this file>
import { test } from 'node:test';
import assert from 'node:assert/strict';
(globalThis as any).Deno.serve = () => ({}); const env = (globalThis as any).Deno.env; env.get = ((g) => (k: string) => g?.(k) ?? 'x')(env.get);
const W = await import('../ai-enrichment-worker/index.ts');
const S = await import('../ai-enrichment-worker/example-source-context.ts');
const T = await import('../ai-enrichment-worker/example-target.ts');

const card = { id: 'e1', lemma: 'sette seg noe fore', pos: 'expression', verification_evidence: { NAOB: { status: 'done', whole_unit_match: true, registered_entry: true, found: true } },
  raw_sources: { source: 'NAOB', source_type: 'uttrykk', glosses: [{ slug: 'sette_3', type: 'reference', anchor_id: '59960673', naob_form: 'sette seg noe fore', context: null, gloss: 'se fore' }] } };
const link = { naob_slug: 'sette_3', anchor_id: '59960673', expression_lemma: 'sette seg noe fore', gloss_type: 'reference', gloss_text: 'se fore', reference_slug: 'fore_3', reference_anchor_id: '52884511' };
const target = { naob_slug: 'fore_1', anchor_id: '52884511', expression_lemma: 'sette seg (noe) fore', gloss_type: 'direct', gloss_text: 'bestemme seg for å gjøre (noe)' };
const load = async (rows: any[], reads: any[] = []) => { const c: any = { kind: 'expression', id: 'e1', lemma: card.lemma, pos: 'expression' };
  await W.loadExpressionContext({ rpc: async (_n: string, a: any) => { const p = a.p_args; if (a.p_kind === 'naob_glosses') reads.push(p);
    const has = (list: any, v: string) => !list || list.map((x: string) => x.toLowerCase()).includes(v.toLowerCase());
    return { data: { fp: 'f', rows: a.p_kind === 'expression_row' ? [structuredClone(card)] : a.p_kind === 'naob_glosses'
      ? rows.filter((r) => has(p.slugs, r.naob_slug) && has(p.lemmas, r.expression_lemma) && has(p.anchors, r.anchor_id) && (!p.gloss_type || p.gloss_type === r.gloss_type) && (!p.with_link || r.reference_slug)) : [] }, error: null }; } } as any, c);
  return JSON.parse(c.selectedContext); };

test('a link whose article was renumbered is followed by its node', async () => {
  const c = await load([link, target]);
  assert.deepEqual(c.definitions, ['bestemme seg for å gjøre (noe)']); assert.equal(c.sources[0].slug, 'fore_1'); assert.equal(c.sources[0].anchor_id, '52884511');
});
test('a node that explains another expression is no basis; a found node costs no further read', async () => {
  const other = await load([link, { ...target, expression_lemma: 'sette seg fast' }]); assert.deepEqual(other.definitions, []);
  const reads: any[] = []; const c = await load([{ ...link, reference_slug: 'fore_1' }, target], reads);
  assert.deepEqual(c.definitions, ['bestemme seg for å gjøre (noe)']); assert.ok(reads.every((p) => !p.anchors));
});

test('one node under two addresses: the same explanation is one basis, different explanations are none', async () => {
  const same = await load([link, target, { ...target, naob_slug: 'fore_2' }]); assert.deepEqual(same.definitions, ['bestemme seg for å gjøre (noe)']); assert.equal(same.sources.length, 1);
  const conflict = await load([link, target, { ...target, naob_slug: 'fore_2', gloss_text: 'gi dyr mat' }]); assert.deepEqual(conflict.definitions, []); assert.equal(conflict.no_definition, true);
});

const rows = (root: string | null, lemma: string, pos: string, forms: Record<string, string[]>) => Object.entries(forms).map(([form_key, primary_values]) =>
  ({ expression_id: 'e1', root_lexeme_id: root, lemma, pos, article_id: 1, form_key, primary_values, alternative_values: [] }));
const elg = rows('r', 'elg', 'noun', { noun_singular_indefinite: ['elg'], noun_singular_definite: ['elgen'] });
const staa = rows(null, 'stå', 'verb', { infinitive: ['stå'], present: ['står'], preterite: ['sto', 'stod'], past_participle: ['stått'], imperative: ['stå'] });
const context = (lemma: string, m: any) => JSON.stringify({ lemma, pos: 'expression', example_morphology: m });
const check = (lemma: string, m: any, nb: string) => T.exampleTarget({ lemma, pos: 'expression', missing: ['example'], context: context(lemma, m), answer: { example_nb: nb } });

test('stå elg: the noun keeps its forms and the verb has its own', () => {
  const m: any = S.componentMorphology('stå elg', [...elg, ...staa]);
  assert.equal(m.lemma, 'elg'); assert.deepEqual(m.other_components.map((c: any) => c.lemma), ['stå']);
  assert.ok(m.other_components[0].forms.some((f: any) => f.value === 'stod'));
  assert.equal(check('stå elg', m, 'Han stod elg mens jeg undersøkte området.').status, 'present');
  assert.equal(check('stå elg', S.componentMorphology('stå elg', elg), 'Han stod elg mens jeg undersøkte området.').status, 'uncertain');
});
test('one source: as before; two confirmed roots with one verb: the verb, as before', () => {
  assert.equal((S.componentMorphology('stå elg', elg) as any).other_components, undefined);
  assert.equal(S.componentMorphology('stå elg', staa)!.lemma, 'stå');
  const root = S.componentMorphology('stå elg', [...elg, ...staa.map((r) => ({ ...r, root_lexeme_id: 'v' }))]) as any; assert.equal(root.lemma, 'stå'); assert.equal(root.other_components, undefined);
});
test('the whole path: the reviewer gets both paradigms, and the rule names them', async () => {
  const candidate: any = { id: 'e1', lemma: 'stå elg', pos: 'expression', selectedContext: JSON.stringify({ lemma: 'stå elg', pos: 'expression', basis: 'expression', sources: [] }) };
  await S.attachExampleSourceContext({ rpc: async () => ({ data: [...elg, ...staa], error: null }) }, [{ candidate, missing: ['example'] }]);
  const m = JSON.parse(candidate.selectedContext).example_morphology; assert.equal(m.other_components[0].lemma, 'stå'); assert.match(T.EXAMPLE_TARGET_RULE, /other_components/);
});

// ---------------------------------------------------------------- the examples at the node (HTML of the cached pages)
const N = await import('../ai-enrichment-worker/naob-node-examples.ts');
const li = (kind: string, body: string, src = '') => `<li>\n <div class="${kind} inline-eske">${body}</div>\n ${src ? `<div class="inline-eske">&#160;(${src})</div>` : ''}</li>`;
const meaning = (gloss: string, items: string, label = '') => `<div class="uttrykksbetydning">${label ? `<div class="betydningsskiller inline-eske"><span class="stil">${label}</span></div>` : ''}<div class="inline-eske">${gloss}</div>${items ? `<ul>${items}</ul>` : ''}</div>`;
const node = (...m: string[]) => `59294534">\n<div><div><div class="uttrykk inline-eske">holde stille</div>${m.join('')}</div></div></div>`;
const stille = node(meaning('s&oslash;rge for at ikke beveger seg', li('redeks', 'fris&oslash;ren bad meg holde hodet stille') + li('sitat', 'hold s&aring; armen stille', '<span>Henrik Ibsen</span> <span class="aar">1895</span>')));
const ctx = (definitions: string[], extra: any = {}) => JSON.stringify({ basis: 'expression', lemma: 'holde stille', definitions, examples: [], sources: [{ provider: 'NAOB', slug: 'holde', anchor_id: '59294534' }], translation_constraints: ['x'], ...extra });
const nodes = (html: string) => new Map([['holde#59294534', html]]);

test('holde stille: the dictionary example reaches the context, and the rule about the construction with it', () => {
  const c = JSON.parse(N.withNaobNodeExamples(ctx(['sørge for at ikke beveger seg']), nodes(stille)));
  assert.deepEqual(c.examples, ['frisøren bad meg holde hodet stille']); assert.equal(c.source_quotes, undefined); assert.ok(c.translation_constraints.includes(N.SOURCE_USE_RULE));
});
test('no editorial example: quotations, the newest first, marked as quotations', () => {
  const html = node(meaning('&#160;i stort omfang', li('sitat', 'han gav sig til', '<span class="aar">1882</span>') + li('sitat', 'han drakk med begge hender', '<span>14.09.2021/26</span>') + li('sitat', 'selger n&aring; aksjer', '<span>04.12.2020/26</span>'), 'muntlig'));
  const c = JSON.parse(N.withNaobNodeExamples(ctx(['[muntlig] i stort omfang']), nodes(html)));
  assert.deepEqual(c.examples, []); assert.deepEqual(c.source_quotes, ['han drakk med begge hender', 'selger nå aksjer']);
});
test('several meanings at one node: each example stays with its own; an unknown text takes none', () => {
  const html = node(meaning('begynne (med)', li('redeks', 'gi seg til med noe')), meaning('&#160;bli', li('redeks', 'gi seg til overnight'), 'dialektalt'));
  const address = { provider: 'NAOB', slug: 'holde', anchor_id: '59294534' };
  const c = JSON.parse(N.withNaobNodeExamples(ctx(['begynne (med)', '[dialektalt] bli'], { senses: [{ ref: 'a', definition: 'begynne (med)', examples: [], address }, { ref: 'b', definition: '[dialektalt] bli', examples: [], address }] }), nodes(html)));
  assert.deepEqual(c.senses.map((s: any) => s.examples), [['gi seg til med noe'], ['gi seg til overnight']]); assert.deepEqual(c.examples, []);
  const other = ctx(['noe helt annet']); assert.equal(N.withNaobNodeExamples(other, nodes(html)), other);
});
test('no examples, no node, no explanation: the context is unchanged to the letter', () => {
  const c = ctx(['holde seg rolig']); assert.equal(N.withNaobNodeExamples(c, nodes(node(meaning('holde seg rolig', '')))), c); assert.equal(N.withNaobNodeExamples(c, new Map()), c);
  const none = ctx([]); assert.equal(N.withNaobNodeExamples(none, nodes(stille)), none);
});
test('the whole path: the worker reads the node of the explanation with the basis', async () => {
  const kinds: any[] = []; const c: any = { kind: 'expression', id: 'e1', lemma: 'holde stille', pos: 'expression' };
  const own = { id: 'e1', lemma: 'holde stille', pos: 'expression', verification_evidence: card.verification_evidence, raw_sources: { source: 'NAOB', source_type: 'uttrykk', glosses: [{ slug: 'holde', type: 'direct', anchor_id: '59294534', naob_form: 'holde stille', context: null, gloss: 'sørge for at ikke beveger seg' }] } };
  await W.loadExpressionContext({ rpc: async (_n: string, a: any) => { kinds.push(a); return { data: { fp: 'f', rows: a.p_kind === 'expression_row' ? [structuredClone(own)] : a.p_kind === 'naob_glosses' ? [{ naob_slug: 'holde', anchor_id: '59294534', expression_lemma: 'holde stille', gloss_type: 'direct', gloss_text: 'sørge for at ikke beveger seg' }]
    : a.p_kind === 'naob_node' ? [{ slug: 'holde', node: stille }] : [] }, error: null }; } } as any, c);
  assert.deepEqual(JSON.parse(c.selectedContext).examples, ['frisøren bad meg holde hodet stille']);
  assert.deepEqual(kinds.filter((k) => k.p_kind === 'naob_node').map((k) => k.p_args), [{ slug: 'holde', anchor_id: '59294534' }]); assert.ok(c.basisManifest.some((m: any) => m.kind === 'naob_node'));
});
