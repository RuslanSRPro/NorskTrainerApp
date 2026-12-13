// M302a. A dictionary definition is the owner. Several explanations in one
// definition are glosses of that owner. Never inherit examples across children.
import { renderOrdbokeneContent, collectOrdbokeneArticleExamples } from './d10-ordbokene-examples.ts';
import { conceptLabel, isLabelItem } from './ordbokene-concepts.ts';

// C-1207-11 (query 1059, «sterk bøyning»): an explanation that is only a reference - a label of the reference role («jf» =
// jamfør) and article references, no text of its own (content "$ $") - is a «see also», never a meaning of this expression.
// Judged by the STRUCTURE of the node, as the extractor of the candidates and the word reader do (C-1117-07/08), not by
// the word «jamfør» in the text: an explanation that mentions a reference beside its own text stays a meaning.
export function isReferenceOnlyExplanation(node: any): boolean {
  return typeof node?.content === 'string' && Array.isArray(node.items) && node.content.replace(/\$/g, '').trim() === '' &&
    node.items.some((i: any) => i?.type_ === 'article_ref') &&
    node.items.some((i: any) => isLabelItem(i) && conceptLabel(String(i.id ?? '')).role === 'reference') &&
    node.items.every((i: any) => i?.type_ === 'article_ref' ||
      (isLabelItem(i) && conceptLabel(String(i.id ?? '')).role === 'reference'));
}
const norm = (s: unknown) => String(s ?? '').normalize('NFC').trim().toLowerCase()
  .replace(/[\[\]]/g, '').replace(/\|/g, '/').replace(/\s*\/\s*/g, '/').replace(/\s+/g, ' ');
export function addressCode(text: string): string {
  let h = 0x811c9dc5;
  for (const ch of text) { h ^= ch.codePointAt(0)!; h = Math.imul(h, 0x01000193) >>> 0; }
  return h.toString(16).padStart(8, '0');
}

export type DefinitionGroup = {
  path: string[]; glosses: string[]; examples: string[]; ref: string; aliases: string[];
};

export function expressionGroups(body: any, article: string): DefinitionGroup[] {
  const groups: DefinitionGroup[] = [];
  function walk(list: any, parent: string[]) {
    if (!Array.isArray(list)) return;
    list.forEach((node: any, i: number) => {
      if (node?.type_ !== 'definition' || !Array.isArray(node.elements)) return;
      const path = [...parent, String(node.id ?? ('#' + i))];
      const glosses = new Set<string>(), quotes = new Set<string>();
      for (const element of node.elements) {
        if (element?.type_ === 'explanation' && !isReferenceOnlyExplanation(element)) {
          const text = renderOrdbokeneContent(element);
          if (text && !/^se\s*:/i.test(text)) glosses.add(text);
        } else if (element?.type_ === 'example') {
          const quote = renderOrdbokeneContent(element.quote);
          if (quote) quotes.add(quote);
        }
      }
      if (glosses.size) groups.push({ path, glosses: [...glosses], examples: [...quotes], ref: '', aliases: [] });
      walk(node.elements, path);
    });
  }
  walk(body?.definitions, []);
  // Keep the old R4 address of the first unambiguous gloss. Never map an
  // old address belonging to two sections to either of them.
  const refs = groups.map(g => [...new Set(g.glosses.map(t => 'ordbokene:' + article + ':' + addressCode(norm(t))))]);
  const counts = new Map<string, number>();
  for (const set of refs) for (const ref of set) counts.set(ref, (counts.get(ref) ?? 0) + 1);
  groups.forEach((g, i) => {
    const unique = refs[i].filter(ref => counts.get(ref) === 1);
    g.ref = unique[0] ?? 'ordbokene:' + article + ':section:' + g.path.join('.') + ':' + addressCode(norm(g.glosses.join('; ')));
    g.aliases = unique.slice(1);
  });
  return groups;
}

// Keep the established source order and cap. A quote can have several owners.
// An unassigned quote never acquires a made-up sense by its position.
export function expressionSourceRows(body: any, expressionId: string, articleId: number, code: string, exact: boolean) {
  const groups = exact && code === 'bm' ? expressionGroups(body, String(articleId)) : [];
  return [...collectOrdbokeneArticleExamples(body)].slice(0,10).map(example_text => {
    const owners = groups.filter(g => g.examples.includes(example_text));
    return { lexeme_id: null, expression_id: expressionId, language_code: code === 'nn' ? 'nn' : 'nb',
      example_text, translation_uk: null, source: 'ordbokene', source_type: 'source_example',
      enrichment_evidence: { source: 'ordbokene', dictionary_code: code, article_id: articleId, expression_id: expressionId,
        ...(groups.length ? { ordbokene_binding: { version: 1, group_count: groups.length,
          paths: owners.map(g => g.path), refs: owners.flatMap(g => [g.ref, ...g.aliases]) } } : {}) },
      updated_at: new Date().toISOString() };
  });
}
