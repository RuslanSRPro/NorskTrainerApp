import {
  containsExactPhrase,
  fetchWithTimeout,
  makeLookup,
  normalizeHtmlText,
  preview,
  type SourceLookupResult,
} from './shared.ts';

// C-1115-10: up to 200 characters of the results around the first match (what really matched)
function matchContext(results: string, query: string): string {
  const at = results.indexOf(query.toLowerCase());
  if (at < 0) return results.slice(0, 200);
  return results.slice(Math.max(0, at - 80), at + query.length + 120);
}

export async function checkSpraakradetLive(
  lemma: string,
  displayForm: string,
): Promise<SourceLookupResult> {
  const query = lemma || displayForm;
  const encoded = encodeURIComponent(query);
  const svarUrl = `https://sprakradet.no/?s=${encoded}`;
  const urls = [svarUrl];

  try {
    const res = await fetchWithTimeout(svarUrl);

    if (!res.ok) {
      return {
        source: 'Språkrådet',
        checked: true,
        found: null,
        quality: 'error',
        registered_entry: false,
        whole_unit_match: false,
        component_match: false,
        usage_match: false,
        urls,
        evidence_label: `Språkrådet HTTP ${res.status}`,
        error: `HTTP ${res.status}`,
      };
    }

    const html = await res.text();
    const text = normalizeHtmlText(html);
    // C-1115-10 (rule of 15.11.2026): a match counts only inside the RESULTS of the search, never in the echo of the
    // query (page title "du søkte etter …", "ditt søk på … gav N treff", the search field). The results start after
    // "ditt søk på <query> gav N treff" and end before the page footer.
    const header = text.match(/ditt søk på .{0,300}? gav (\d[\d .]*) treff/);
    const resultsStart = header ? (header.index ?? 0) + header[0].length : -1;
    const footerAt = resultsStart >= 0
      ? [text.indexOf('aktuelt om språkrådet kontakt', resultsStart), text.indexOf('meld deg på nyhetsbrev', resultsStart),
        text.indexOf('besøksadresse', resultsStart)]
        .filter((i) => i >= 0).reduce((a, b) => Math.min(a, b), text.length)
      : -1;
    const results = resultsStart >= 0 ? text.slice(resultsStart, footerAt) : '';
    const exact = resultsStart >= 0 && containsExactPhrase(results, query);

    const noResults =
      /ingen\s+treff\s+på/i.test(text) ||
      /ingen\s+resultater\s+for/i.test(text) ||
      /0\s+treff/i.test(text) ||
      /gav\s+ingen\s+treff/i.test(text) ||
      text.includes('fant ingen treff');

    const emptyPage = text.length < 500;

    // C-1115-10: a page that is neither "no results" nor a recognizable result list - check incomplete, no level
    if (!noResults && !emptyPage && resultsStart < 0) {
      return {
        source: 'Språkrådet',
        checked: false,
        found: false,
        quality: 'not_checked',
        registered_entry: false,
        whole_unit_match: false,
        component_match: false,
        usage_match: false,
        urls,
        evidence_label: 'Språkrådet: search page not recognized; check incomplete',
        raw_preview: { check_incomplete: true, incomplete_reason: 'sprakradet_page_unrecognized', preview: text.slice(0, 300) },
      };
    }

    if (noResults || emptyPage) {
      return makeLookup(
        'Språkrådet',
        false,
        'not_found',
        false,
        false,
        false,
        false,
        urls,
        'Språkrådet: no normative reference found',
        '',
      );
    }

    if (exact) {
      return {
        source: 'Språkrådet',
        checked: true,
        found: true,
        quality: 'search_page_match',
        registered_entry: false,
        whole_unit_match: false,
        component_match: false,
        usage_match: false,
        urls,
        evidence_label: 'Språkrådet: exact match inside the search results',
        raw_preview: {
          results_found: header ? header[1].trim() : null,
          match_context: matchContext(results, query),
          preview: text.slice(0, 300),
        },
      };
    }
  } catch (e) {
    return {
      source: 'Språkrådet',
      checked: true,
      found: null,
      quality: 'error',
      registered_entry: false,
      whole_unit_match: false,
      component_match: false,
      usage_match: false,
      urls,
      evidence_label: 'Språkrådet lookup failed',
      error: e instanceof Error ? e.message : String(e),
    };
  }

  return makeLookup(
    'Språkrådet',
    false,
    'not_found',
    false,
    false,
    false,
    false,
    urls,
    'Språkrådet: no normative reference found',
    '',
  );
}