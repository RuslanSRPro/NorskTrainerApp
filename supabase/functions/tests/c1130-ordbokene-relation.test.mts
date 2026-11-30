// C-1130 (reproduction, written BEFORE any fix): Ordbokene explanations carry labels not only as type_ "entity" but
// also as type_ "relation" (el = eller, jf = jamfør, mots, sms_er, t_forsk_f; all in the concept snapshot).
// C-1117-07/08 taught the five readers the "entity" form only. Fixtures: cached bm articles gullsmed 21561 and
// dekke 9542 (fields the readers use), exported by 804/807 on 30.11.2026.
// node --experimental-strip-types --test supabase/functions/tests/c1130-ordbokene-relation.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { register } from 'node:module';
register('data:text/javascript,' + encodeURIComponent(`
export async function resolve(specifier, context, next) {
  if (specifier.startsWith('https://deno.land/')) return { url: 'data:text/javascript,export const serve=()=>{}', shortCircuit: true };
  if (specifier.startsWith('https://esm.sh/')) {
    return { url: 'data:text/javascript,export const createClient=()=>{throw new Error("stub")}', shortCircuit: true };
  }
  return next(specifier, context);
}`));
const { articleContext } = await import('../ai-enrichment-worker/pos-sense-guard.ts');
const { renderOrdbokeneContent } = await import('../_shared/d10-ordbokene-examples.ts');
const pv = await import('../read-word-preview/preview.ts');
const ex = await import('../ordbokene-expression-extractor/index.ts');
const { parseHomographArticle } = await import('../_shared/d10-homograph-cards.ts');

const fixture = (name: string) => JSON.parse(readFileSync(new URL(`./fixtures/${name}`, import.meta.url), 'utf8'));
const gullsmed = fixture('ordbokene_gullsmed_21561.json');
const dekke = fixture('ordbokene_dekke_9542.json');
const ctx = (a: any, id: string, lemma: string, pos: string) => JSON.parse(articleContext(a, id, lemma, pos, 'bm'));
const explanations = (node: any): any[] => {
  const out: any[] = [];
  const walk = (x: any) => { if (Array.isArray(x)) return x.forEach(walk); if (!x || typeof x !== 'object') return;
    if (x.type_ === 'sub_article') return; if (x.type_ === 'explanation') out.push(x); Object.values(x).forEach(walk); };
  walk(node);
  return out;
};
const goldsmithText = 'person som bearbeider eller selger gjenstander av edle metaller';
const gullsmedEl = explanations(gullsmed.body).find((x) => x.content.startsWith('person som bearbeider'));
const gullsmedJf = explanations(gullsmed.body).find((x) => x.content === '$ $');

test('fixtures carry the relation items (precondition)', () => {
  assert.deepEqual(gullsmedEl.items.map((i: any) => [i.type_, i.id]), [['relation', 'el']]);
  assert.deepEqual(gullsmedJf.items.map((i: any) => i.type_), ['relation', 'article_ref']);
});

test('articleContext: gullsmed keeps the goldsmith sense, read with "eller"', () => {
  const c = ctx(gullsmed, '21561', 'gullsmed', 'noun');
  assert.ok(c.senses.some((s: any) => s.definition === goldsmithText), JSON.stringify(c.senses.map((s: any) => s.definition)));
});

test('articleContext: gullsmed "jf. juveler" is a see-also reference, not an own sense or definition text', () => {
  const c = ctx(gullsmed, '21561', 'gullsmed', 'noun');
  assert.ok(!c.senses.some((s: any) => /jamfør/.test(s.definition)), 'jf must not become a sense text');
  assert.ok(JSON.stringify(c.see_also ?? []).includes('juveler'), 'juveler must stay as a reference');
});

test('articleContext: gullsmed main (first) sense is the goldsmith, not "= marihøne"', () => {
  const c = ctx(gullsmed, '21561', 'gullsmed', 'noun');
  assert.equal(c.senses[0]?.definition, goldsmithText);
});

test('articleContext: dekke 9542:15 keeps "referere eller rapportere fra"', () => {
  const c = ctx(dekke, '9542', 'dekke', 'verb');
  const s = c.senses.find((x: any) => x.sense_id === '9542:15');
  assert.ok(s && /referere eller rapportere fra/.test(s.definition), JSON.stringify(s));
});

test('examples renderer: a node with "el" renders instead of being skipped', () => {
  assert.equal(renderOrdbokeneContent(gullsmedEl), goldsmithText);
});

test('word preview: gullsmed definitions include the goldsmith sense', () => {
  assert.ok(pv.articleDefinitions(gullsmed).includes(goldsmithText), JSON.stringify(pv.articleDefinitions(gullsmed)));
});

test('expression extractor: "el" is read as "eller", never as the raw code', () => {
  assert.equal(ex.renderContent(gullsmedEl), goldsmithText);
});

test('homograph cards: gullsmed definitions carry "eller", without a hole', () => {
  const p = parseHomographArticle(gullsmed, 21561, 'gullsmed', 'noun');
  assert.ok(p?.definitions.some((d: string) => d.includes('bearbeider eller selger')), JSON.stringify(p?.definitions));
});
