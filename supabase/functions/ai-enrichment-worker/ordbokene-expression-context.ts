import { isExactExpressionArticle } from '../verification/adapters/expression-article.ts';
import { renderOrdbokeneContent, collectOrdbokeneArticleExamples } from '../_shared/d10-ordbokene-examples.ts';

export async function ownExpressionSnapshot(payload: any, articleId: string, lemma: string,
  fetchedAt: string, expected: { fetched_at: string; json_sha256: string }) {
  const bytes = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(JSON.stringify(payload)));
  const hash = Array.from(new Uint8Array(bytes), b => b.toString(16).padStart(2, '0')).join('');
  if (fetchedAt !== expected.fetched_at || hash !== expected.json_sha256) {
    throw new Error('ORDBOKENE_EXPRESSION_SNAPSHOT_CHANGED');
  }
  if (!isExactExpressionArticle(payload, articleId, lemma.replace(/^å\s+/i, '')) &&
      !isExactExpressionArticle(payload, articleId, lemma)) throw new Error('ORDBOKENE_EXPRESSION_IDENTITY_CHANGED');
  const definitions: string[] = [];
  function visit(node: any) {
    if (!node || typeof node !== 'object') return;
    if (Array.isArray(node)) { node.forEach(visit); return; }
    if (node.type_ === 'sub_article') return;
    if (node.type_ === 'explanation') {
      const text = renderOrdbokeneContent(node);
      if (text && !/^se\s*:/i.test(text)) definitions.push(text);
      return;
    }
    if (node.elements) visit(node.elements);
    if (node.definitions) visit(node.definitions);
  }
  visit(payload.body?.definitions);
  return { article_id: articleId, dictionary_code: 'bm', definitions: [...new Set(definitions)],
    examples: [...collectOrdbokeneArticleExamples(payload)], snapshot: { fetched_at: fetchedAt, json_sha256: hash } };
}
