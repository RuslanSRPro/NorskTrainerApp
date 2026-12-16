// C-1216-16 (16.12.2026, holde stille): NAOB shows how an expression is used at the expression itself («frisøren bad meg holde
// hodet stille»), but only the explanation was kept - 11 of 1032 contexts had an example, 1921 of 2235 cached nodes have one.
// The examples are read from the cached page at the node of the explanation and stay with THEIR meaning.
import { decodeEntities } from '../_shared/d10-naob-forms.ts';
import { naobOwnText } from '../_shared/naob-own-text.ts';

export type NaobNodeMeaning = { gloss: string; examples: string[]; quotes: string[] };
const text = (html: string) => decodeEntities(html.replace(/<[^>]*>/g, ' ')).replace(/&hellip;/g, '…').replace(/\u00a0/g, ' ').replace(/\s+/g, ' ')
  .replace(/\s+([,;.:!?)])/g, '$1').replace(/\(\s+/g, '(').trim();
const key = (v: unknown) => naobOwnText(String(v ?? '')).replace(/^\s*(?:\[[^\]]*\]\s*)+/, '').normalize('NFC').toLowerCase().replace(/[^\p{L}\p{N}]+/gu, ' ').trim();

/** The meanings of one expression node: explanation, editorial examples (redeks), quotations (sitat; the newest first). */
export function parseNaobNode(node: string): NaobNodeMeaning[] {
  return node.split('class="uttrykksbetydning"').slice(1).map((chunk) => {
    const cut = chunk.search(/<ul\b|class="[^"]*sitatseksjon/);
    const own = cut >= 0 ? chunk.slice(0, cut) : chunk;
    const gloss = [...own.matchAll(/<div class="inline-eske">([\s\S]*?)<\/div>/g)].map((m) => text(m[1])).join(' ').replace(/\s+([,;])/g, '$1').trim();
    const take = (re: RegExp) => [...chunk.matchAll(re)];
    const examples = [...new Set(take(/<div class="redeks inline-eske">([\s\S]*?)<\/div>/g).map((m) => text(m[1])).filter(Boolean))].slice(0, 3);
    const quotes = take(/<div class="sitat inline-eske">([\s\S]*?)<\/div>/g).map((m, order) => {
      const source = chunk.slice(m.index! + m[0].length).split('class="sitat inline-eske"')[0].split('</li>')[0];
      const years = [...text(source.replace(/^[^<]*>/, '')).matchAll(/\b(1[5-9]\d\d|20\d\d)\b/g)].map((y) => Number(y[1]));
      return { t: text(m[1]), year: years.length ? Math.max(...years) : 0, order };
    }).filter((q) => q.t && q.t.length <= 240).sort((a, b) => b.year - a.year || a.order - b.order).slice(0, 2).map((q) => q.t);
    return { gloss, examples, quotes };
  });
}
/** The meaning of this explanation: the same text; a node with one meaning needs no comparison. */
export function meaningOf(meanings: NaobNodeMeaning[], definition: string): NaobNodeMeaning | null {
  if (meanings.length === 1) return meanings[0];
  const same = meanings.filter((m) => key(m.gloss) && key(m.gloss) === key(definition));
  return same.length === 1 ? same[0] : null;
}

export const SOURCE_USE_RULE = 'context.examples (and the examples of a sense) are dictionary examples of this expression; source_quotes are quotations: ' +
  'use them to see the meaning and the construction, never copy a quotation as the example. The translation keeps the construction they show: ' +
  'who acts, and whether the action is directed at an object.';
/** The context with the NAOB examples of its own explanations. nodes: `${slug}#${anchor_id}` -> the HTML of the node. */
export function withNaobNodeExamples(context: string, nodes: Map<string, string>): string {
  const c = JSON.parse(context);
  if (c.basis !== 'expression' || !nodes.size) return context;
  const found = (address: any, definition: unknown) => {
    const node = address?.provider === 'NAOB' || address?.source === 'NAOB' ? nodes.get(`${address.slug}#${address.anchor_id}`) : undefined;
    return node && typeof definition === 'string' ? meaningOf(parseNaobNode(node), definition) : null;
  };
  let used = false;
  const add = (target: any, m: NaobNodeMeaning | null) => {
    if (!m || (!m.examples.length && !m.quotes.length)) return;
    target.examples = [...new Set([...(target.examples ?? []), ...m.examples])].slice(0, 4);
    if (!m.examples.length) target.source_quotes = [...new Set([...(target.source_quotes ?? []), ...m.quotes])].slice(0, 2);
    used = true;
  };
  if (Array.isArray(c.senses)) for (const s of c.senses) add(s, found(s.address, s.definition));
  else if ((c.definitions ?? []).length === 1) for (const s of c.sources ?? []) add(c, found(s, c.definitions[0]));
  if (!used) return context;
  return JSON.stringify({ ...c, translation_constraints: [...(c.translation_constraints ?? []), SOURCE_USE_RULE] });
}
