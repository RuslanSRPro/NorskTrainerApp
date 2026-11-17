// C-1117-08: Ordbokene labels in the other readers (expression extractor, examples, word preview) and the label that
// stands in the way of a main sense. node --experimental-strip-types --test supabase/functions/tests/ordbokene-labels-other.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { register } from 'node:module';
// the extractor and the preview import Deno-only modules at the top: stubbed (no server is started, no client made)
register('data:text/javascript,' + encodeURIComponent(`
export async function resolve(specifier, context, next) {
  if (specifier.startsWith('https://deno.land/')) return { url: 'data:text/javascript,export const serve=()=>{}', shortCircuit: true };
  if (specifier.startsWith('https://esm.sh/')) {
    return { url: 'data:text/javascript,export const createClient=()=>{throw new Error("stub")}', shortCircuit: true };
  }
  return next(specifier, context);
}`));
const ex = await import('../ordbokene-expression-extractor/index.ts');
const pv = await import('../read-word-preview/preview.ts');
const { renderOrdbokeneContent } = await import('../_shared/d10-ordbokene-examples.ts');
const { articleContext, blockingUndecidedLabels } = await import('../ai-enrichment-worker/pos-sense-guard.ts');

const fixture = (name: string) => JSON.parse(readFileSync(new URL(`./fixtures/${name}`, import.meta.url), 'utf8'));
const subArticles = (article: any) => {
  const out: any[] = [];
  const walk = (x: any) => { if (Array.isArray(x)) return x.forEach(walk); if (!x || typeof x !== 'object') return;
    if (x.type_ === 'sub_article') out.push(x); Object.values(x).forEach(walk); };
  walk(article);
  return new Map(out.map((s) => [s.article?.lemmas?.[0]?.lemma, s]));
};
const preview = (sub: any) => ex.collectFirstExplanation(sub.article?.body) ?? ex.collectFirstExplanation(sub);
const explanations = (node: any) => {
  const out: any[] = [];
  const walk = (x: any) => { if (Array.isArray(x)) return x.forEach(walk); if (!x || typeof x !== 'object') return;
    if (x.type_ === 'explanation') out.push(x); Object.values(x).forEach(walk); };
  walk(node);
  return out;
};

test('expressions: the own explanation of lyse ut / ta ut reads the label; ta opp keeps its first explanation', () => {
  const lyse = subArticles(fixture('ordbokene_lyse_36321.json'));
  const ta = subArticles(fixture('ordbokene_ta_59502.json'));
  assert.equal(preview(lyse.get('lyse ut')), 'kunngjøre at det er åpent for å søke, stemme eller lignende');   // was "... stemme [e_l]"
  assert.equal(preview(ta.get('ta ut')), 'hente ut (gode, verdi eller lignende)');                            // was "(gode, verdi [e_l])"
  assert.equal(preview(ta.get('ta opp')), 'gi plass til (på skole)');
  assert.equal(preview(lyse.get('lyse for noen')), 'om eldre forhold: kunngjøre offentlig at et par skal gifte seg');
  // the label of the parent word ("i overført betydning" on lyse 36321:7) never reaches an expression
  for (const [lemma, sub] of lyse) assert.ok(!String(preview(sub)).includes('overført'), String(lemma));
  // the labelled explanation of ta opp itself (its third sense) is read whole
  const labelled = explanations(ta.get('ta opp').article.body).find((e) => e.items?.some((i: any) => i.type_ === 'entity'));
  assert.equal(ex.renderContent(labelled), 'legge fram (en sak eller lignende)');
});

test('expressions: unknown code stays visible, a reference-only explanation and a nested sub-article are skipped', () => {
  assert.equal(ex.renderContent({ content: 'noe $', items: [{ type_: 'entity', id: 'zzz' }] }), 'noe [zzz]');
  const sub = { type_: 'sub_article', article: { body: { definitions: [{ type_: 'definition', elements: [
    { type_: 'explanation', content: '$ $', items: [{ type_: 'entity', id: 'jf' }, { type_: 'article_ref', lemmas: [{ lemma: 'lysing' }] }] },
    { type_: 'explanation', content: 'eget innhold $', items: [{ type_: 'entity', id: 'el' }] },
  ] }] } } };
  assert.equal(preview(sub), 'eget innhold eller');
  const nestedOnly = { definitions: [{ type_: 'definition', elements: [
    { type_: 'sub_article', article: { body: { definitions: [{ type_: 'definition', elements: [
      { type_: 'explanation', content: 'innhold i et annet uttrykk', items: [] }] }] } } }] }] };
  assert.equal(ex.collectFirstExplanation(nestedOnly), null);
});

test('examples: a known label is read instead of dropping the example; an unknown code still skips it', () => {
  assert.equal(renderOrdbokeneContent({ content: 'ta medisin $', items: [{ type_: 'entity', id: 'e_l' }] }), 'ta medisin eller lignende');
  assert.equal(renderOrdbokeneContent({ content: 'det er $ godt', items: [{ type_: 'entity', id: 'mots' }] }), 'det er motsatt godt');
  assert.equal(renderOrdbokeneContent({ content: 'noe $', items: [{ type_: 'entity', id: 'zzz' }] }), null);
});

test('word preview: the label is shown as its expansion, no hole in the explanation', () => {
  assert.deepEqual(pv.articleDefinitions(fixture('ordbokene_lyse_36321.json')),
    ['gi fra seg lys', 'skinne, stråle', 'i overført betydning: tydelig og klart bære preg av noe']);
});

test('main sense refused: the unknown / unclassified label of a basis sense is named', () => {
  const article = fixture('ordbokene_lyse_36321.json');
  const withCode = (code: string) => {
    const a = structuredClone(article);
    const walk = (x: any) => { if (Array.isArray(x)) return x.forEach(walk); if (!x || typeof x !== 'object' || x.type_ === 'sub_article') return;
      if (x.type_ === 'explanation' && x.items?.[0]?.id === 'overf') x.items[0].id = code; Object.values(x).forEach(walk); };
    walk(a.body.definitions);
    return JSON.parse(articleContext(a, '36321', 'lyse', 'verb', 'bm'));
  };
  assert.equal(blockingUndecidedLabels(withCode('zzz')), 'zzz@36321:7');
  assert.equal(blockingUndecidedLabels(withCode('off')), 'off@36321:7');
  assert.equal(blockingUndecidedLabels(withCode('overf')), '');
});
