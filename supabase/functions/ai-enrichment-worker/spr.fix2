// supabase/functions/ai-enrichment-worker/source-page-recognition.ts
// C-1207-19 stage B, fix after the review of 10.12.2026: a source answer becomes a snapshot of the basis only when it is
// RECOGNIZED as that source's normal answer - an article, a listing with candidates, or the source's normal "nothing
// found". Anything else (a service / error page with HTTP 200, an empty body, broken JSON, an unknown structure) is a
// technical outcome (D73: SOURCE_CHECK_INCOMPLETE, retried) and never replaces the last good snapshot.
import { parseNaobArticle, parseNaobSearch, renderedHtml } from '../_shared/d10-naob-forms.ts';

const visibleText = (html: string) => renderedHtml(html).replace(/<!--[\s\S]*?-->/g, ' ').replace(/<[^>]+>/g, ' ')
  .replace(/&nbsp;|&#160;| /g, ' ').replace(/\s+/g, ' ');

/** a NAOB article page: the heading of an article (class="oppslagsord"); null = not an article page */
export function naobArticlePage(html: string): 'article' | null {
  if (typeof html !== 'string' || !html.trim()) return null;
  return parseNaobArticle(html).status === 'no_article' ? null : 'article';
}

/** a NAOB search page: 'hits' (a listing with candidates) or 'empty' (an explicit zero: «0 treff i artikler» or a range
 *  «av 0», and no positive count anywhere on the page); null = not recognized. «finnes ikke som oppslagsord» alone is not
 *  "empty" (no headword does not exclude hits inside articles); a positive count without readable candidates is null. */
export function naobSearchPage(html: string): 'hits' | 'empty' | null {
  if (typeof html !== 'string' || !html.trim()) return null;
  const listing = parseNaobSearch(html);
  if (listing.entries.length > 0) return 'hits';
  const text = visibleText(html);
  const counts = [...text.matchAll(/(\d+)\s+treff\b/gi)].map((m) => Number(m[1]));
  if (listing.total !== null) counts.push(listing.total);
  if (counts.some((n) => n > 0)) return null;   // NAOB says it has hits we cannot read: never "empty"
  const explicitZero = listing.total === 0 || /\b0\s+treff\s+i\s+artikler\b/i.test(text);
  return explicitZero ? 'empty' : null;
}

// a Lexin node as the readers use it: numeric id, a type, a text (or none)
const lexinNode = (n: any) => n !== null && typeof n === 'object' && !Array.isArray(n) &&
  (typeof n.id === 'number' || (typeof n.id === 'string' && /^\d+$/.test(n.id))) &&
  typeof n.type === 'string' && n.type.trim() !== '' && (n.text === undefined || n.text === null || typeof n.text === 'string');

/** a Lexin findwords answer. Supported formats only (as the source check reads Lexin): {result: [[node, ...], ...]} or a
 *  top-level list of sections [[node, ...], ...]; every section a list of nodes {id, type, text}. 'empty' only for the
 *  explicit empty answers [] and {"result": []}; anything else (empty body, broken JSON, {}, {"data": []}, [{}], a
 *  section that is not a node list, a node without id / type) is null = not recognized. */
export function lexinAnswer(text: string): { kind: 'answer' | 'empty'; value: unknown } | null {
  if (typeof text !== 'string' || !text.trim()) return null;
  let data: any;
  try { data = JSON.parse(text); } catch { return null; }
  return lexinValue(data);
}
/** the same recognition for a stored value (a cached answer written before this rule is checked again) */
export function lexinValue(data: any): { kind: 'answer' | 'empty'; value: unknown } | null {
  const isObject = data !== null && typeof data === 'object' && !Array.isArray(data);
  if (isObject && Object.keys(data).some((k) => k !== 'result' && Array.isArray(data[k]))) return null;   // another list: unknown
  const sections = Array.isArray(data) ? data : isObject && Array.isArray(data.result) ? data.result : null;
  if (!Array.isArray(sections)) return null;
  // an answer that reports an error is no answer; an empty object answer has `result` as its ONLY key (agreed rule)
  if (isObject && ['error', 'errors', 'message', 'status'].some((k) => k in data)) return null;
  if (sections.length === 0) return isObject && Object.keys(data).length !== 1 ? null : { kind: 'empty', value: data };
  if (!sections.every((s: unknown) => Array.isArray(s) && s.length > 0 && s.every(lexinNode))) return null;
  return { kind: 'answer', value: data };
}
