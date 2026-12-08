import { isExactExpressionArticle } from '../verification/adapters/expression-article.ts';
import { renderOrdbokeneContent, collectOrdbokeneArticleExamples } from '../_shared/d10-ordbokene-examples.ts';
import { conceptLabel, isLabelItem } from '../_shared/ordbokene-concepts.ts';   // C-1207-11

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
/** The texts of the article's own explanations (nested sub-articles not entered), without the «see also» ones. */
export function ownExplanationTexts(definitionsNode: unknown): string[] {
  const definitions: string[] = [];
  function visit(node: any) {
    if (!node || typeof node !== 'object') return;
    if (Array.isArray(node)) { node.forEach(visit); return; }
    if (node.type_ === 'sub_article') return;
    if (node.type_ === 'explanation') {
      if (isReferenceOnlyExplanation(node)) return;
      const text = renderOrdbokeneContent(node);
      if (text && !/^se\s*:/i.test(text)) definitions.push(text);
      return;
    }
    if (node.elements) visit(node.elements);
    if (node.definitions) visit(node.definitions);
  }
  visit(definitionsNode);
  return definitions;
}

export async function ownExpressionSnapshot(payload: any, articleId: string, lemma: string,
  fetchedAt: string, expected: { fetched_at: string; json_sha256: string }) {
  const bytes = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(JSON.stringify(payload)));
  const hash = Array.from(new Uint8Array(bytes), b => b.toString(16).padStart(2, '0')).join('');
  if (fetchedAt !== expected.fetched_at || hash !== expected.json_sha256) {
    throw new Error('ORDBOKENE_EXPRESSION_SNAPSHOT_CHANGED');
  }
  if (!isExactExpressionArticle(payload, articleId, lemma.replace(/^å\s+/i, '')) &&
      !isExactExpressionArticle(payload, articleId, lemma)) throw new Error('ORDBOKENE_EXPRESSION_IDENTITY_CHANGED');
  const definitions = ownExplanationTexts(payload.body?.definitions);
  return { article_id: articleId, dictionary_code: 'bm', definitions: [...new Set(definitions)],
    examples: [...collectOrdbokeneArticleExamples(payload)], snapshot: { fetched_at: fetchedAt, json_sha256: hash } };
}
