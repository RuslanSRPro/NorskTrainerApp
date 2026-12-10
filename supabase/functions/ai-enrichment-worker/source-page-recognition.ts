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

/** a NAOB search page: 'hits' (listing with candidates) or 'empty' (NAOB's normal "no hit": «0 treff i artikler» /
 *  «finnes ikke som oppslagsord», as the verification adapter reads it, or a range «av 0»); null = not recognized */
export function naobSearchPage(html: string): 'hits' | 'empty' | null {
  if (typeof html !== 'string' || !html.trim()) return null;
  const listing = parseNaobSearch(html);
  if (listing.entries.length > 0) return 'hits';
  if (listing.total !== null && listing.total > 0) return null;   // NAOB says it has hits we cannot read: not "empty"
  if (listing.total === 0) return 'empty';
  return /\b0\s+treff\s+i\s+artikler\b|finnes ikke som oppslagsord/i.test(visibleText(html)) ? 'empty' : null;
}

/** a Lexin findwords answer: 'answer' (sections with nodes) or 'empty' (a well-formed answer without sections: [] or
 *  {result: []}); null = empty body, broken JSON or an unknown structure (also «{}») */
export function lexinAnswer(text: string): { kind: 'answer' | 'empty'; value: unknown } | null {
  if (typeof text !== 'string' || !text.trim()) return null;
  let data: any;
  try { data = JSON.parse(text); } catch { return null; }
  return lexinValue(data);
}
/** the same recognition for a stored value (a cached answer written before this rule is checked again) */
export function lexinValue(data: any): { kind: 'answer' | 'empty'; value: unknown } | null {
  const sections = Array.isArray(data) ? data
    : data && typeof data === 'object' ? (['result', 'results', 'data', 'words'].map((k) => data[k]).find((v) => Array.isArray(v)) ?? null)
    : null;
  if (!Array.isArray(sections)) return null;
  // a section is a node list (or one node object, as the source check also accepts); anything else is unknown
  if (sections.some((s: unknown) => !(Array.isArray(s) || (s !== null && typeof s === 'object')))) return null;
  return { kind: sections.some((s: any) => Array.isArray(s) ? s.length > 0 : true) ? 'answer' : 'empty', value: data };
}
