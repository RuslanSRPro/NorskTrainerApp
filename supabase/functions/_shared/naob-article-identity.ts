// C-1207-01 (decided 07.12.2026): identity of a NAOB article, apart from its content fingerprint.
// NAOB renumbers homograph articles (fare_2 was the verb on 22.11 and is the noun on 07.12; være_2, dør_2, lys_3, si_2,
// komme_1, ha_3 alike): an address with a homograph number is NOT a lasting identifier of an article. The sha256 of a
// snapshot only says "same text"; it cannot tell an edited article from another article. This module answers that.
// Pure functions (no network, no database): used by the gloss extractor (publication) and the forms worker (R9 and a
// bound card), tested in Node.
//
// Three answers (agreed 07.12.2026):
//   article_updated        positive signs of the same article: same headword and at least one own definition text or
//                          own anchor kept (an editor may change the rest);
//   identity_incompatible  a PROVEN contradiction: another headword, or another part of speech when both are known;
//   identity_undetermined  everything else: anchors gone, texts edited, too few signs, page not parsed. Not "another
//                          article": the earlier data stay, nothing is counted as a fresh confirmation, nothing is lowered.
// A new search is allowed after the last two; an automatic rebinding only when exactly one candidate is positive.
// The stored AI translation never takes part (only the source's own stored data).
import { naobDeclaredPos, naobFormList, normalizeWord, parseNaobArticle } from './d10-naob-forms.ts';

export const NAOB_IDENTITY_VERSION = 'naob_article_identity_v1';

export type NaobIdentity = {
  version?: string;
  headword: string | null;
  pos_bases: string[];
  forms: string[];
  definitions: string[];
  anchors: string[];
};

export type NaobIdentityVerdict = 'article_updated' | 'identity_incompatible' | 'identity_undetermined';
export type NaobIdentityComparison = { verdict: NaobIdentityVerdict; reasons: string[] };

// A definition compared without case, spacing and edge punctuation; very short texts prove nothing.
const MIN_DEFINITION_CHARS = 6;
export function normalizeNaobDefinition(text: string | null | undefined): string {
  return String(text ?? '').normalize('NFC').toLowerCase().replace(/\s+/g, ' ')
    .replace(/^[\s;,.:|]+|[\s;,.:|]+$/g, '').trim();
}

// The anchors NAOB gives its blocks (id="53285175") inside the first article of the page.
export function naobAnchorIds(html: string): string[] {
  const start = html.indexOf('class="oppslagsord"');
  const body = start >= 0 ? html.slice(start) : html;
  return [...new Set([...body.matchAll(/\bid="(\d{4,})"/g)].map((m) => m[1]))];
}

export function naobIdentityOf(html: string | null | undefined): NaobIdentity | null {
  if (!html) return null;
  const article = parseNaobArticle(html);
  if (article.status === 'no_article' || !article.headword) return null;
  const pos_bases = article.pos_bases?.length ? article.pos_bases : naobDeclaredPos(article.pos);
  return {
    version: NAOB_IDENTITY_VERSION,
    headword: normalizeWord(article.headword),
    pos_bases: [...new Set(pos_bases)].sort(),
    forms: article.status === 'ok' ? naobFormList(article.headword, article).sort() : [],
    definitions: [...new Set(article.definitions.map(normalizeNaobDefinition)
      .filter((d) => d.length >= MIN_DEFINITION_CHARS))],
    anchors: naobAnchorIds(html),
  };
}

// What is kept about an article from before (an R9 decision, a bound card, a former publication); any field may be
// missing. definition: the stored text of an R9 decision ("a | b | c", the article's definitions joined).
export type NaobStoredIdentity = Partial<NaobIdentity> & { definition?: string | null };

function storedDefinitions(stored: NaobStoredIdentity): string[] {
  const list = [...(stored.definitions ?? []), ...String(stored.definition ?? '').split(/\s+\|\s+/)];
  return [...new Set(list.map(normalizeNaobDefinition).filter((d) => d.length >= MIN_DEFINITION_CHARS))];
}

export function compareNaobIdentity(stored: NaobStoredIdentity | null | undefined,
  current: NaobIdentity | null | undefined): NaobIdentityComparison {
  if (!current) return { verdict: 'identity_undetermined', reasons: ['current_article_not_parsed'] };
  if (!stored) return { verdict: 'identity_undetermined', reasons: ['nothing_stored'] };
  const reasons: string[] = [];
  const storedHead = stored.headword ? normalizeWord(stored.headword) : null;
  if (storedHead && current.headword && storedHead !== current.headword) {
    return { verdict: 'identity_incompatible', reasons: ['headword_differs'] };
  }
  const storedPos = [...new Set(stored.pos_bases ?? [])];
  if (storedPos.length && current.pos_bases.length && !storedPos.some((p) => current.pos_bases.includes(p))) {
    return { verdict: 'identity_incompatible', reasons: ['part_of_speech_differs'] };
  }
  if (storedHead && current.headword === storedHead) reasons.push('same_headword');
  if (storedPos.length && current.pos_bases.length) reasons.push('same_part_of_speech');
  const defs = storedDefinitions(stored);
  const sharedDefinition = defs.some((d) => current.definitions.includes(d));
  const sharedAnchor = (stored.anchors ?? []).some((a) => current.anchors.includes(a));
  if (sharedDefinition) reasons.push('own_definition_kept');
  if (sharedAnchor) reasons.push('own_anchor_kept');
  // positive: the headword is not contradicted and a sign of its own is kept
  if ((sharedDefinition || sharedAnchor) && (!storedHead || current.headword === storedHead)) {
    return { verdict: 'article_updated', reasons };
  }
  reasons.push(defs.length || (stored.anchors ?? []).length ? 'own_signs_not_found' : 'no_own_signs_stored');
  return { verdict: 'identity_undetermined', reasons };
}

// The candidate articles of one headword (all homographs from the NAOB search, never by number or fetch time):
//   unique     exactly one candidate keeps the stored identity (article_updated) -> may be rebound automatically;
//   ambiguous  several candidates keep it -> problem list, nothing rebound;
//   none       no candidate keeps it (only contradictions / undetermined) -> problem list, nothing rebound.
export type NaobCandidate = { slug: string; identity: NaobIdentity | null };
export type NaobResolution =
  | { status: 'unique'; slug: string; comparisons: Array<{ slug: string } & NaobIdentityComparison> }
  | { status: 'ambiguous' | 'none'; slugs: string[]; comparisons: Array<{ slug: string } & NaobIdentityComparison> };

export function resolveNaobArticle(stored: NaobStoredIdentity | null | undefined,
  candidates: NaobCandidate[]): NaobResolution {
  const comparisons = candidates.map((c) => ({ slug: c.slug, ...compareNaobIdentity(stored, c.identity) }));
  const positive = comparisons.filter((c) => c.verdict === 'article_updated').map((c) => c.slug);
  if (positive.length === 1) return { status: 'unique', slug: positive[0], comparisons };
  return { status: positive.length > 1 ? 'ambiguous' : 'none', slugs: positive, comparisons };
}

// Stored identity of an R9 decision row (private.d10_naob_homograph_cards_v1): a noun article of the main card's
// lemma, its definitions joined by " | " and the forms of the decision evidence.
export function storedIdentityOfDecision(lemma: string, row: { definition?: string | null; evidence?: any }): NaobStoredIdentity {
  const forms = Array.isArray(row?.evidence?.forms) ? row.evidence.forms.map(String) : [];
  const anchors = Array.isArray(row?.evidence?.identity?.anchors) ? row.evidence.identity.anchors.map(String) : [];
  return { headword: normalizeWord(lemma), pos_bases: ['noun'], forms, anchors, definition: row?.definition ?? null };
}
