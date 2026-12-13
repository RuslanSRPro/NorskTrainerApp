import { isExactExpressionArticle } from '../verification/adapters/expression-article.ts';
import { renderOrdbokeneContent, collectOrdbokeneArticleExamples } from '../_shared/d10-ordbokene-examples.ts';
import { expressionGroups, isReferenceOnlyExplanation } from '../_shared/ordbokene-expression-groups.ts';
export { isReferenceOnlyExplanation };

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
  return articleContext(payload, articleId, fetchedAt, hash);
}

// Earlier verified subarticles do not always pin a snapshot. Only an exact
// registered BM expression, read through the publication manifest, qualifies.
// This branch never replaces a missing/mismatched *pinned* snapshot.
export async function unpinnedExpressionSnapshot(cache: any, articleId: string, lemma: string) {
  if (!cache?.fetched_at || !isExactExpressionArticle(cache.payload, articleId, lemma)) return null;
  const bytes = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(JSON.stringify(cache.payload)));
  const hash = Array.from(new Uint8Array(bytes), b => b.toString(16).padStart(2, '0')).join('');
  const snapshot = articleContext(cache.payload, articleId, cache.fetched_at, hash);
  return snapshot.groups.length ? snapshot : null;
}

function articleContext(payload: any, articleId: string, fetchedAt: string, hash: string) {
  const definitions = ownExplanationTexts(payload.body?.definitions);
  const groups = expressionGroups(payload.body, articleId);
  return { article_id: articleId, dictionary_code: 'bm', groups, definitions: [...new Set(definitions)],
    examples: [...collectOrdbokeneArticleExamples(payload)], snapshot: { fetched_at: fetchedAt, json_sha256: hash } };
}
