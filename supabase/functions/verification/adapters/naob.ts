import {
  containsExactPhrase,
  countTokenHits,
  delay,
  fetchJson,
  fetchText,
  getTokens,
  includesAny,
  makeLookup,
  normalizeHtmlText,
  normalizeForMatch,
  type AuthoritativeRelationCandidate,
  type EvidenceQuality,
  type SourceLookupResult,
} from './shared.ts';
import { basePos, NORWEGIAN_POS_PATTERN, posScope, type PosScope, type PosScopedLookup } from './pos-scope.ts';
// C-1115-06: the NAOB page parsers the family and forms workers already use (headword, part of speech, links).
import { normalizeWord as naobWord, parseNaobArticle, parseNaobSearch, parseNaobSenses, naobDeclaredPos, withNaobSenseMeaning, type NaobSense } from '../../_shared/d10-naob-forms.ts';

// D10 15.10.2026 (agreed, step B): parts of speech NAOB shows for the word.
//   article page:  "<lemma> &#160; substantiv" (article heading);
//   search page:   "N treff <lemma> verb ... <lemma> substantiv ..." (one
//                  line per article: headword + part of speech).
// A search page that only mentions the word (no headword line) gives no POS.
function decodeEntities(text: string): string {
  return text
    .replace(/&aring;/g, 'å').replace(/&oslash;/g, 'ø').replace(/&aelig;/g, 'æ')
    .replace(/&eacute;/g, 'é').replace(/&#x27;|&#39;/g, "'")
    .replace(/&#x([0-9a-f]+);/gi, (m, h) => (h.toLowerCase() === 'a0' ? '&#160;' : String.fromCodePoint(parseInt(h, 16))))
    .replace(/&#(\d+);/g, (m, d) => (d === '160' ? '&#160;' : String.fromCodePoint(Number(d))))
    .replace(/\u00a0/g, '&#160;');
}

function escapeRegExp(value: string): string {
  return value.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

export function naobPartsOfSpeech(
  responses: Array<{ url: string; text: string }>,
  query: string,
): { article: string[]; listing: string[] } {
  const lemma = escapeRegExp(normalizeForMatch(query));
  const article = new Set<string>();
  const listing = new Set<string>();
  if (!lemma) return { article: [], listing: [] };
  const heading = new RegExp(`(?:^|\\s)${lemma}\\s*(?:\\d+\\s*)?&#160;\\s*(${NORWEGIAN_POS_PATTERN})\\b`, 'g');
  const line = new RegExp(`(?:\\d+\\s+treff|\\.\\.\\.|…)\\s+${lemma}\\s+(?:\\d+\\s+)?(${NORWEGIAN_POS_PATTERN})\\b`, 'g');
  for (const { url, text } of responses) {
    const t = decodeEntities(text);
    if (url.includes('/ordbok/')) for (const m of t.matchAll(heading)) article.add(m[1]);
    const zero = t.includes('0 treff i artikler') || t.includes('finnes ikke som oppslagsord');
    if (!zero) for (const m of t.matchAll(line)) listing.add(m[1]);
  }
  return { article: [...article], listing: [...listing] };
}

export function naobPosScope(
  responses: Array<{ url: string; text: string }>,
  query: string,
  pos: string | null | undefined,
): PosScope {
  const found = naobPartsOfSpeech(responses, query);
  const scope = posScope(pos, [...found.article, ...found.listing], null);
  const has = (list: string[]) => list.map(basePos).some((p) => p !== null && p === scope.requested_pos);
  const pos_basis = has(found.article) ? 'naob_article_heading'
    : has(found.listing) ? 'naob_search_listing'
    : found.article.length ? 'naob_article_heading'
    : found.listing.length ? 'naob_search_listing' : null;
  return { ...scope, pos_basis };
}

function extractNAOBRelationCandidates(
  text: string,
  query: string,
  url: string,
): AuthoritativeRelationCandidate[] {
  const candidates: AuthoritativeRelationCandidate[] = [];
  const normalizedQuery = normalizeForMatch(query);

  const patterns: Array<{
    pattern: RegExp;
    relation_type: AuthoritativeRelationCandidate['relation_type'];
    label: string;
  }> = [
    {
      pattern:
        /(?:beslektet med|beslektet)\s+([a-zæøåA-ZÆØÅ][a-zæøåA-ZÆØÅ\s-]{2,50})/gi,
      relation_type: 'derived_candidate',
      label: 'NAOB related/derived reference',
    },
    {
      pattern:
        /(?:avledet av)\s+([a-zæøåA-ZÆØÅ][a-zæøåA-ZÆØÅ\s-]{2,50})/gi,
      relation_type: 'derived_candidate',
      label: 'NAOB derived reference',
    },
    {
      pattern:
        /(?:sammensatt av)\s+([a-zæøåA-ZÆØÅ][a-zæøåA-ZÆØÅ\s-]{2,50})/gi,
      relation_type: 'compound_component_candidate',
      label: 'NAOB compound component reference',
    },
    {
      // D10 15.10.2026: "annet ledd hus" (sykehus) names the head only; the
      // whole phrase is kept as target, compound-candidate-promoter takes the
      // first part as lemma minus the head.
      pattern:
        /(annet ledd\s+[a-zæøåA-ZÆØÅ][a-zæøåA-ZÆØÅ-]{1,49})/gi,
      relation_type: 'compound_component_candidate',
      label: 'NAOB compound head reference (annet ledd)',
    },
  ];

  for (const { pattern, relation_type, label } of patterns) {
    for (const match of text.matchAll(pattern)) {
      const rawTarget = match[1] ?? '';

      const target = normalizeForMatch(rawTarget)
        .replace(/\b(?:og|eller|med|til|i|på|for|av)\s*$/i, '')
        .replace(/\s+/g, ' ')
        .trim();

      if (!target) continue;
      if (target === 'annet ledd') continue;
      if (target === normalizedQuery) continue;
      if (target.length < 3) continue;
      if (target.length > 80) continue;
      if (target.split(' ').length > 8) continue;

      candidates.push({
        relation_type,
        target_text: target,
        source: 'NAOB',
        confidence: 'medium',
        evidence_label: label,
        url,
      });
    }
  }

  const queryTokens = getTokens(query);

  if (queryTokens.length > 1) {
    const parentheticalPattern =
      /([a-zæøåA-ZÆØÅ][a-zæøåA-ZÆØÅ\s-]{2,50})\s+\(([^)]+)\)/gi;

    for (const match of text.matchAll(parentheticalPattern)) {
      const base = normalizeForMatch(match[1] ?? '');
      const particle = normalizeForMatch(match[2] ?? '');

      if (!base || !particle) continue;

      const combined = normalizeForMatch(`${base} ${particle}`);

      if (combined !== normalizedQuery) continue;
      if (base === normalizedQuery) continue;
      if (base.length < 3) continue;
      if (base.length > 80) continue;
      if (base.split(' ').length > 6) continue;

      candidates.push({
        relation_type: 'related_candidate',
        target_text: base,
        source: 'NAOB',
        confidence: 'medium',
        evidence_label: 'NAOB expression parenthetical variant',
        url,
      });
    }
  }

  const seen = new Set<string>();

  return candidates.filter((candidate) => {
    const key = `${candidate.relation_type}:${candidate.target_text}`;
    if (seen.has(key)) return false;
    seen.add(key);
    return true;
  });
}

function mergeRelations(
  ...groups: Array<AuthoritativeRelationCandidate[] | undefined>
): AuthoritativeRelationCandidate[] {
  const merged: AuthoritativeRelationCandidate[] = [];
  const seen = new Set<string>();

  for (const group of groups) {
    for (const candidate of group ?? []) {
      const key = `${candidate.source}:${candidate.relation_type}:${candidate.target_text}`;
      if (seen.has(key)) continue;

      seen.add(key);
      merged.push(candidate);
    }
  }

  return merged;
}

// C-1115-05: see checkNAOBLive
const NAOB_API_ENABLED = false;

export async function checkNAOBLive(
  lemma: string,
  displayForm: string,
  // D10 15.10.2026 (step B): card part of speech; optional, additive.
  pos?: string | null,
): Promise<PosScopedLookup> {
  const query = (lemma || displayForm).trim();
  const queryNoAa = query.replace(/^å\s+/i, '').trim();
  const variants = Array.from(new Set([query, queryNoAa].filter(Boolean)));

  const [htmlResult, apiResult] = await Promise.allSettled([
    checkNAOBHtml(query, variants, pos),
    // C-1115-05 (decided 15.11.2026): the NAOB API addresses (/api/lemma, /api/search) answer 404 and gave no match
    // for any word (query 555): 2 of 5 requests per variant were wasted against the NAOB limit. Off; code kept.
    NAOB_API_ENABLED ? checkNAOBApi(query, variants) : Promise.resolve(null),
  ]);

  const html: PosScopedLookup | null = htmlResult.status === 'fulfilled' ? htmlResult.value : null;
  // D10 (step B): POS comes from the HTML pages (the API answers 404).
  const pos_scope: PosScope = html?.pos_scope ?? posScope(pos, [], null);
  const api = apiResult.status === 'fulfilled' ? apiResult.value : null;

  const qualityRank: Record<EvidenceQuality, number> = {
    registered_entry: 5,
    structured_entry_match: 4,
    learner_dictionary: 4,
    exact_expression_match: 3,
    normative_reference: 2,
    usage_example_match: 2,
    search_page_match: 1,
    component_match: 1,
    not_found: -1,
    not_checked: -2,
    error: -3,
  };

  const htmlRank = html ? qualityRank[html.quality] ?? -2 : -2;
  const apiRank = api ? qualityRank[api.quality] ?? -2 : -2;

  const winner = apiRank >= htmlRank ? api : html;
  const loser = apiRank >= htmlRank ? html : api;

  // C-1115-07: an incomplete answer is never turned into "not found" (that would read as a complete check)
  const htmlPreview = (html?.raw_preview ?? null) as Record<string, unknown> | null;
  if (html && htmlPreview && typeof htmlPreview === 'object' && htmlPreview.check_incomplete === true) {
    return { ...html, evidence_label: `NAOB (HTML): ${html.evidence_label}`, pos_scope };
  }
  if (!html || html.quality === 'not_checked') {
    // NAOB pages could not be read at all (all requests failed)
    return {
      source: 'NAOB', checked: false, found: false, quality: 'not_checked',
      registered_entry: false, whole_unit_match: false, component_match: false, usage_match: false,
      urls: html?.urls ?? [],
      evidence_label: 'NAOB: pages unavailable; check incomplete',
      raw_preview: { html_result: html?.evidence_label ?? 'NAOB HTML failed', check_incomplete: true, incomplete_reason: 'naob_unavailable' },
      error: html?.error ?? (htmlResult.status === 'rejected' ? String(htmlResult.reason).slice(0, 300) : undefined),
      authoritative_relations: [],
      pos_scope,
    };
  }

  if (
    !winner ||
    winner.quality === 'not_found' ||
    winner.quality === 'not_checked'
  ) {
    return {
      source: 'NAOB',
      checked: true,
      found: false,
      quality: 'not_found',
      registered_entry: false,
      whole_unit_match: false,
      component_match: false,
      usage_match: false,
      urls: [...(html?.urls ?? []), ...(api?.urls ?? [])],
      evidence_label:
        'NAOB: both HTML and API lookup completed; no match found',
      raw_preview: {
        html_result: html?.evidence_label,
        api_result: api?.evidence_label,
      },
      authoritative_relations: mergeRelations(
        html?.authoritative_relations,
        api?.authoritative_relations,
      ),
      pos_scope,
    };
  }

  return {
    ...winner,
    evidence_label: `NAOB (${apiRank >= htmlRank ? 'API' : 'HTML'} primary): ${
      winner.evidence_label
    }${loser ? ` | crosscheck: ${loser.evidence_label}` : ''}`,
    urls: [...new Set([...(winner.urls ?? []), ...(loser?.urls ?? [])])],
    authoritative_relations: mergeRelations(
      winner.authoritative_relations,
      loser?.authoritative_relations,
    ),
    pos_scope,
  };
}

function withPos(scope: PosScope, result: SourceLookupResult): PosScopedLookup {
  return { ...result, pos_scope: scope };
}

// C-1115-06 (decided 15.11.2026): a single word is checked by NAOB's own index, then by its article.
//   1. the search page lists NAOB's articles: headword + part of speech + link (gå_1, gå_2 ...);
//   2. index lines with this headword and the card's part of speech -> the articles themselves are opened (max 3);
//   3. article opened, its headword = the word and part of speech = the card's -> own article (registered_entry, 5);
//      C-1115-07 (rule of 15.11.2026): an index line is only a CANDIDATE for an article, never a level by itself.
//      Article not opened (fetch failed) or opened but not confirmed -> check incomplete (raw_preview.check_incomplete,
//      found = false): no level from NAOB in this attempt, the card is not lowered, the last confirmed NAOB evidence
//      is kept (trigger d10_keep_confirmed_evidence_v1), the next analysis tries again;
//      headword listed only with another part of speech -> other part of speech.
//   Several articles of the same part of speech are kept apart (naob_articles), never merged into one meaning.
//   null = the index gave nothing for this headword (page unreadable, no line): the older path below decides.
const NAOB_MAX_ARTICLES = 3;

// C-1115-11 (decided 15.11.2026), part of speech of a NAOB article for a word card:
//   heading + part of speech = the card's            -> own article (5);
//   part of speech clearly another                    -> other part of speech (no stars; the card is decided by all
//                                                        sources together - grey + "problem words", never hidden);
//   part of speech missing / label we do not know     -> candidate, no stars, the check is COMPLETE (the same page gives
//                                                        the same answer); the label is kept (pos_undetermined) for the
//                                                        report of unknown labels;
//   article not opened (failure) / page contradicts the index line -> check incomplete, retried later.
//   Index lines with a label we do not know are opened too (the article may be the card's part of speech).
//   The index shows only its first page: no line for the word on a truncated list -> check incomplete.
// C-1116-02: definitions = the article's own explanations (parseNaobArticle), kept for the AI translation context
// C-1116-12: senses = the same article's senses as separate records (id, number, usage, definition, examples)
type NaobOpened = { slug: string; url: string; label: string | null; base: string | null; listed: string | null; definitions?: string[];
  senses?: NaobSense[]; bases?: string[] };

async function openNaobArticle(lemma: string, slug: string, url: string, listed: string | null):
  Promise<{ ok: NaobOpened & { text: string; headwordOk: boolean } } | { error: string }> {
  try {
    const html = await fetchText(url);
    const article = parseNaobArticle(html);
    const headwordOk = article.status !== 'no_article' && article.headword === lemma;
    return { ok: { slug, url, label: article.pos, base: basePos(article.pos), bases: article.pos_bases ?? naobDeclaredPos(article.pos), listed, text: headwordOk ? normalizeHtmlText(html) : '', headwordOk,
      definitions: headwordOk ? article.definitions.slice(0, 6).map((d) => d.slice(0, 300)) : [],
      senses: headwordOk ? parseNaobSenses(html).slice(0, 8) : [] } };
  } catch (error) {
    return { error: (error instanceof Error ? error.message : String(error)).slice(0, 200) };
  }
}

function naobArticleDecision(
  query: string,
  pos: string | null | undefined,
  searchUrl: string,
  base: Record<string, unknown>,
  confirmed: Array<NaobOpened & { text: string }>,
  undetermined: NaobOpened[],
  other: NaobOpened[],
  anomalies: Array<Record<string, unknown>>,
  failed: Array<Record<string, unknown>>,
): PosScopedLookup {
  const requested = posScope(pos, [], null).requested_pos;
  const strip = (o: NaobOpened) => ({ slug: o.slug, url: o.url, pos: o.label,
    ...(o.bases?.length ? { article_pos_bases: o.bases } : {}) });
  // C-1116-02: confirmed articles keep their own explanations (AI context for a card without an Ordbøkene article)
  const stripConfirmed = (o: NaobOpened) => ({ ...strip(o), ...(o.definitions?.length ? { definitions: o.definitions } : {}),
    ...(o.senses?.length ? { senses: o.senses } : {}) });
  const details = {
    ...base,
    naob_articles: confirmed.map(stripConfirmed),
    ...(undetermined.length ? { pos_undetermined: true, undetermined: undetermined.map((o) => ({ slug: o.slug, url: o.url, label: o.label, listed_label: o.listed })) } : {}),
    ...(other.length ? { other_pos_articles: other.map(strip) } : {}),
    ...(anomalies.length ? { not_confirmed: anomalies } : {}),
    ...(failed.length ? { failed } : {}),
  };
  if (confirmed.length) {
    const text = confirmed[0].text;
    return withPos(posScope(pos, confirmed.flatMap((o) => o.bases?.length ? o.bases : [o.label ?? '']), 'naob_article_heading'), makeLookup(
      'NAOB', true, 'registered_entry', true, true, false,
      includesAny(text, ['eksempel', 'sitat', 'sitater']),
      confirmed.map((o) => o.url),
      `NAOB HTML: own article opened (${confirmed.map((o) => decodeURIComponent(o.slug)).join(', ')})`,
      { ...details, preview: text.slice(0, 400) },
      extractNAOBRelationCandidates(text, query, confirmed[0].url),
    ));
  }
  if (failed.length || anomalies.length) {
    const fetchFailed = failed.length > 0;
    return withPos(posScope(pos, [], 'naob_search_listing'), makeLookup(
      'NAOB', false, 'not_checked', false, false, false, false, [searchUrl],
      fetchFailed
        ? 'NAOB HTML: article candidate in the NAOB index not opened (fetch failed); check incomplete'
        : 'NAOB HTML: article candidate in the NAOB index not confirmed by the article; check incomplete',
      { ...details, check_incomplete: true, incomplete_reason: fetchFailed ? 'article_fetch_failed' : 'article_not_confirmed' },
      [],
    ));
  }
  if (undetermined.length) {
    const scope: PosScope = {
      requested_pos: requested,
      found_pos: [...new Set(other.map((o) => o.base).filter((b): b is string => Boolean(b)))],
      pos_match: 'unknown',
      pos_basis: 'naob_article_heading',
    };
    return withPos(scope, makeLookup(
      'NAOB', true, 'search_page_match', false, false, false, false, undetermined.map((o) => o.url),
      `NAOB HTML: article of this headword, part of speech not determined (${undetermined.map((o) => o.label || 'none').join(', ')}); candidate`,
      details,
      [],
    ));
  }
  return withPos(posScope(pos, other.flatMap((o) => o.bases?.length ? o.bases : naobDeclaredPos(o.label)), 'naob_article_heading'), makeLookup(
    'NAOB', true, 'search_page_match', false, false, false, false, other.map((o) => o.url),
    `NAOB HTML: own article only as ${other.map((o) => o.label).join(', ')}`,
    details,
    [],
  ));
}

async function checkNAOBWordByIndex(query: string, pos?: string | null): Promise<PosScopedLookup | null> {
  const lemma = naobWord(query);
  if (!lemma || getTokens(lemma).length !== 1) return null;
  const searchUrl = `https://naob.no/s%C3%B8k?q=${encodeURIComponent(lemma)}`;
  let searchHtml: string;
  try {
    searchHtml = await fetchText(searchUrl);
  } catch {
    return null;
  }
  const listing = parseNaobSearch(searchHtml);
  const own = listing.entries.filter((e) => e.headword === lemma);
  const requested = posScope(pos, [], null).requested_pos;

  const sort = (o: NaobOpened & { text: string; headwordOk: boolean },
    confirmed: Array<NaobOpened & { text: string }>, undetermined: NaobOpened[], other: NaobOpened[],
    anomalies: Array<Record<string, unknown>>) => {
    const listedBases = naobDeclaredPos(o.listed);
    const bases = o.bases ?? naobDeclaredPos(o.label);
    if (!o.headwordOk) {
      anomalies.push({ slug: o.slug, url: o.url, reason: 'headword_differs' });
    } else if (!requested || bases.includes(requested)) {
      if (requested && bases.length > 1) {
        const scoped = (o.senses ?? []).filter((s) => s.pos === requested).map(withNaobSenseMeaning);
        confirmed.push({ ...o, label: requested, base: requested,
          senses: scoped, definitions: scoped.map((s) => s.definition).filter(Boolean) });
      } else confirmed.push(o);
    } else if (!bases.length) {
      undetermined.push(o);
    } else if (requested && listedBases.includes(requested)) {
      // the index line said the card's part of speech, the article says another: page contradicts the index
      anomalies.push({ slug: o.slug, url: o.url, reason: 'article_pos_differs_from_index', label: o.label });
    } else {
      other.push(o);
    }
  };

  if (!own.length) {
    // C-1115-08: no index line - the word's own page is opened and its heading checked the same strict way
    const directUrl = `https://naob.no/ordbok/${encodeURIComponent(lemma)}`;
    // C-1116-01: with ONE article NAOB answers the search with the article itself (redirect to /ordbok/<word>):
    // that page is parsed as it is, without a second request
    const searchAsArticle = parseNaobArticle(searchHtml);
    let res: Awaited<ReturnType<typeof openNaobArticle>>;
    if (!listing.entries.length && searchAsArticle.status !== 'no_article' && searchAsArticle.headword) {
      const headwordOk = searchAsArticle.headword === lemma;
      res = { ok: { slug: encodeURIComponent(lemma), url: directUrl, label: searchAsArticle.pos, base: basePos(searchAsArticle.pos),
        listed: null, bases: searchAsArticle.pos_bases ?? naobDeclaredPos(searchAsArticle.pos), text: headwordOk ? normalizeHtmlText(searchHtml) : '', headwordOk,
        definitions: headwordOk ? searchAsArticle.definitions.slice(0, 6).map((d) => d.slice(0, 300)) : [],
        senses: headwordOk ? parseNaobSenses(searchHtml).slice(0, 8) : [] } };
    } else {
      await delay(100);
      res = await openNaobArticle(lemma, encodeURIComponent(lemma), directUrl, null);
    }
    // C-1116-01: the own page could not be loaded (not "no such page") - check incomplete, not the older path
    if ('error' in res && !res.error.includes('HTTP 404')) {
      return withPos(posScope(pos, [], null), makeLookup(
        'NAOB', false, 'not_checked', false, false, false, false, [searchUrl, directUrl],
        'NAOB HTML: own page of the word not loaded; check incomplete',
        { naob_index: [], listing_total: listing.total, failed: [{ url: directUrl, error: res.error }], check_incomplete: true, incomplete_reason: 'article_fetch_failed' },
        [],
      ));
    }
    if ('ok' in res && res.ok.headwordOk) {
      const confirmed: Array<NaobOpened & { text: string }> = [];
      const undetermined: NaobOpened[] = [];
      const other: NaobOpened[] = [];
      const anomalies: Array<Record<string, unknown>> = [];
      sort(res.ok, confirmed, undetermined, other, anomalies);
      return naobArticleDecision(query, pos, searchUrl, { naob_index: [], listing_total: listing.total, direct_article: true },
        confirmed, undetermined, other, anomalies, []);
    }
    // C-1115-11: the index shows only its first page - no line for the word on a truncated list is not an answer
    const truncated = listing.shown !== null && listing.total !== null && listing.shown < listing.total;
    if (truncated) {
      return withPos(posScope(pos, [], null), makeLookup(
        'NAOB', false, 'not_checked', false, false, false, false, [searchUrl, directUrl],
        `NAOB HTML: no index line on the first page (${listing.shown} of ${listing.total}); check incomplete`,
        { naob_index: [], listing_total: listing.total, listing_shown: listing.shown, check_incomplete: true, incomplete_reason: 'naob_index_truncated' },
        [],
      ));
    }
    return null;
  }

  const index = own.map((e) => ({ slug: e.slug, pos: e.pos, url: `https://naob.no/ordbok/${e.slug}` }));
  // lines of the card's part of speech first, then lines with a label we do not know (may be the card's)
  const toOpen = requested
    ? [...index.filter((e) => naobDeclaredPos(e.pos).includes(requested)), ...index.filter((e) => !naobDeclaredPos(e.pos).length)]
    : index;

  if (!toOpen.length) {
    return withPos(posScope(pos, own.map((e) => e.pos), 'naob_search_listing'), makeLookup(
      'NAOB', true, 'search_page_match', false, false, false, false, [searchUrl],
      `NAOB HTML: headword in the NAOB index only as ${own.map((e) => e.pos).join(', ')}`,
      { naob_index: index, listing_total: listing.total },
      [],
    ));
  }

  const confirmed: Array<NaobOpened & { text: string }> = [];
  const undetermined: NaobOpened[] = [];
  const other: NaobOpened[] = index
    .filter((e) => requested && naobDeclaredPos(e.pos).length && !naobDeclaredPos(e.pos).includes(requested))
    .map((e) => ({ slug: e.slug, url: e.url, label: e.pos, base: basePos(e.pos), bases: naobDeclaredPos(e.pos), listed: e.pos }));
  const anomalies: Array<Record<string, unknown>> = [];
  const failed: Array<Record<string, unknown>> = [];
  for (const e of toOpen.slice(0, NAOB_MAX_ARTICLES)) {
    await delay(100);
    const res = await openNaobArticle(lemma, e.slug, e.url, e.pos);
    if ('error' in res) {
      failed.push({ slug: e.slug, url: e.url, error: res.error });
      if (res.error.includes('HTTP 429') || res.error.includes('HTTP 503')) await delay(500);
      continue;
    }
    sort(res.ok, confirmed, undetermined, other, anomalies);
  }
  return naobArticleDecision(query, pos, searchUrl, { naob_index: index, listing_total: listing.total },
    confirmed, undetermined, other, anomalies, failed);
}

// C-1206-03: the older HTML path reads up to 6 pages (own page, search, quoted search per variant). A page that failed
// (any error except HTTP 404 = no such page) may be the one that holds the entry: an answer weaker than an exact /
// registered match is then an unfinished check, not "not found" and not only a component / search-page signal.
async function checkNAOBHtml(
  query: string,
  variants: string[],
  pos?: string | null,
): Promise<PosScopedLookup> {
  const errors: string[] = [];
  const result = await checkNAOBHtmlPages(query, variants, pos, errors);
  const failed = errors.filter((e) => !/HTTP 404\b/.test(e));
  const strong = ['registered_entry', 'structured_entry_match', 'exact_expression_match'];
  if (!failed.length || result.quality === 'not_checked' || strong.includes(result.quality)) return result;
  const preview = (result.raw_preview ?? null) as Record<string, unknown> | null;
  if (preview && typeof preview === 'object' && preview.check_incomplete === true) return result;
  return {
    ...result, found: false, quality: 'not_checked', registered_entry: false, whole_unit_match: false,
    component_match: false, usage_match: false,
    evidence_label: `NAOB HTML: ${failed.length} page(s) not read; check incomplete (${result.evidence_label})`,
    raw_preview: { check_incomplete: true, incomplete_reason: 'naob_page_failed', failed: failed.slice(0, 4),
      partial_answer: result.quality },
    error: failed.slice(0, 4).join(' | '),
    authoritative_relations: [],
  };
}

async function checkNAOBHtmlPages(
  query: string,
  variants: string[],
  pos: string | null | undefined,
  errors: string[],
): Promise<PosScopedLookup> {
  // C-1115-06: a single word goes by NAOB's index and article first
  const byIndex = await checkNAOBWordByIndex(query, pos);
  if (byIndex) return byIndex;

  const urls: string[] = [];
  const responses: Array<{ url: string; text: string }> = [];

  for (const variant of variants) {
    const encoded = encodeURIComponent(variant);
    const quoted = encodeURIComponent(`"${variant}"`);

    const candidateUrls = [
      `https://naob.no/ordbok/${encoded}`,
      `https://naob.no/s%C3%B8k?q=${encoded}`,
      `https://naob.no/s%C3%B8k?q=${quoted}`,
    ];

    for (const url of candidateUrls) {
      urls.push(url);

      try {
        const text = normalizeHtmlText(await fetchText(url));
        if (text) responses.push({ url, text });
      } catch (error) {
        const msg = error instanceof Error ? error.message : String(error);
        errors.push(`${url}: ${msg}`);

        if (msg.includes('HTTP 429') || msg.includes('HTTP 503')) {
          await delay(500);
        }
      }

      await delay(100);
    }
  }

  if (!responses.length) {
    return {
      source: 'NAOB',
      checked: false,
      found: null,
      quality: 'not_checked',
      registered_entry: false,
      whole_unit_match: false,
      component_match: false,
      usage_match: false,
      urls,
      evidence_label: 'NAOB HTML unavailable',
      error: errors.slice(0, 4).join(' | '),
      authoritative_relations: [],
    };
  }

  const scope = naobPosScope(responses, query, pos);
  const tokens = getTokens(query);
  const isMultiword = tokens.length > 1;

  for (const { url, text } of responses) {
    const exact = containsExactPhrase(text, query);
    const entryMarkers = includesAny(text, [
      'betydning og bruk',
      'innholdsfortegnelse',
      'full bokmålsnorm',
      'etymologi',
      'uttale',
      'bøyning',
      'ordbok',
    ]);

    const relations = extractNAOBRelationCandidates(text, query, url);

    // C-1115-08: only an expression signal here; a single word is registered only by its parsed heading (above)
    if (isMultiword && url.includes('/ordbok/') && exact && entryMarkers) {
      return withPos(scope, makeLookup(
        'NAOB',
        true,
        isMultiword ? 'exact_expression_match' : 'registered_entry',
        !isMultiword,
        true,
        false,
        includesAny(text, ['eksempel', 'sitat', 'sitater']),
        [url],
        isMultiword
          ? 'NAOB HTML: exact multiword signal on dictionary page; not registered entry'
          : 'NAOB HTML: registered entry page exact match',
        text,
        relations,
      ));
    }
  }

  for (const { url, text } of responses) {
    if (!containsExactPhrase(text, query)) continue;

    const zeroTreff =
      text.includes('0 treff i artikler') ||
      text.includes('finnes ikke som oppslagsord') ||
      text.includes('0 treff');

    if (zeroTreff) continue;

    const isEntryUrl = url.includes('/ordbok/');

    const strongEntryIndicators = includesAny(text, [
      'substantiv',
      'verb',
      'adjektiv',
      'adverb',
      'preposisjon',
      'pronomen',
      'konjunksjon',
      'interjeksjon',
      'genus',
      'bøyning',
      'etymologi',
      'uttale',
      'betydning og bruk',
      'innholdsfortegnelse',
      'full bokmålsnorm',
    ]);

    const relations = extractNAOBRelationCandidates(text, query, url);

    if (isMultiword && isEntryUrl && strongEntryIndicators) {   // C-1115-08: see above
      return withPos(scope, makeLookup(
        'NAOB',
        true,
        isMultiword ? 'exact_expression_match' : 'registered_entry',
        !isMultiword,
        true,
        false,
        includesAny(text, ['eksempel', 'sitat', 'sitater']),
        [url],
        isMultiword
          ? 'NAOB HTML: inferred multiword dictionary-page signal; not registered entry'
          : 'NAOB HTML: inferred registered entry from dictionary structure',
        text,
        relations,
      ));
    }

    return withPos(scope, makeLookup(
      'NAOB',
      true,
      'search_page_match',
      false,
      false,
      false,
      false,
      [url],
      'NAOB HTML: exact phrase on search page; not registered entry',
      text,
      relations,
    ));
  }

  let bestComponent: { url: string; text: string; hits: number } | null = null;

  for (const { url, text } of responses) {
    const hits = countTokenHits(text, tokens);

    if (!bestComponent || hits > bestComponent.hits) {
      bestComponent = { url, text, hits };
    }
  }

  if (tokens.length > 1 && bestComponent && bestComponent.hits > 0) {
    const relations = extractNAOBRelationCandidates(
      bestComponent.text,
      query,
      bestComponent.url,
    );

    return withPos(scope, makeLookup(
      'NAOB',
      true,
      'component_match',
      false,
      false,
      true,
      false,
      [bestComponent.url],
      `NAOB HTML: component evidence ${bestComponent.hits}/${tokens.length}`,
      bestComponent.text,
      relations,
    ));
  }

  return withPos(scope, makeLookup(
    'NAOB',
    false,
    'not_found',
    false,
    false,
    false,
    false,
    urls,
    'NAOB HTML: no match found',
    '',
    [],
  ));
}

async function checkNAOBApi(
  query: string,
  variants: string[],
): Promise<SourceLookupResult> {
  const urls: string[] = [];
  const errors: string[] = [];

  for (const variant of variants) {
    const encoded = encodeURIComponent(variant);
    const lemmaUrl = `https://naob.no/api/lemma/${encoded}`;
    const searchUrl = `https://naob.no/api/search?q=${encoded}&limit=10`;

    urls.push(lemmaUrl, searchUrl);

    try {
      const data = await fetchJson(lemmaUrl);
      const json = JSON.stringify(data);

      if (containsExactPhrase(json, variant)) {
        const isMultiword = getTokens(variant).length > 1;

        return makeLookup(
          'NAOB',
          true,
          isMultiword ? 'exact_expression_match' : 'registered_entry',
          !isMultiword,
          true,
          false,
          false,
          [lemmaUrl],
          isMultiword
            ? 'NAOB API: lemma endpoint exact multiword signal; not registered entry'
            : 'NAOB API: direct lemma endpoint registered entry',
          json.slice(0, 700),
          [],
        );
      }
    } catch (e) {
      errors.push(`lemma: ${e instanceof Error ? e.message : String(e)}`);
    }

    await delay(100);

    try {
      const data = await fetchJson(searchUrl);
      const json = JSON.stringify(data);

      if (containsExactPhrase(json, variant)) {
        return makeLookup(
          'NAOB',
          true,
          'search_page_match',
          false,
          false,
          false,
          false,
          [searchUrl],
          'NAOB API: search endpoint exact match; not registered entry',
          json.slice(0, 700),
          [],
        );
      }

      const tokens = getTokens(variant);
      const hits = countTokenHits(json, tokens);

      if (tokens.length > 1 && hits > 0) {
        return makeLookup(
          'NAOB',
          true,
          'component_match',
          false,
          false,
          true,
          false,
          [searchUrl],
          `NAOB API: component evidence ${hits}/${tokens.length}`,
          json.slice(0, 700),
          [],
        );
      }
    } catch (e) {
      errors.push(`search: ${e instanceof Error ? e.message : String(e)}`);
    }

    await delay(100);
  }

  return makeLookup(
    'NAOB',
    false,
    'not_found',
    false,
    false,
    false,
    false,
    urls,
    `NAOB API: no match. Errors: ${errors.slice(0, 3).join(', ')}`,
    '',
    [],
  );
}