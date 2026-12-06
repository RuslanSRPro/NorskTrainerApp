import {
  containsExactPhrase,
  fetchWithTimeout,
  makeLookup,
  normalizeForMatch,
  preview,
  type SourceLookupResult,
} from './shared.ts';
import { posScope, type PosScopedLookup } from './pos-scope.ts';
import { isLexinLemmaType, lexinLemmaKey } from '../../_shared/lexin-lemma.ts';
import { parseLexinSenses, type SourceSense } from '../../_shared/source-senses.ts';
// C-1201-05: Lexin category node types that carry the Norwegian part of speech
const LEXIN_NORWEGIAN_CATEGORY_TYPES = new Set(['E-kat', 'N-kat']);

// C-1117-17 (agreed 17.11.2026): the bokmål-ukrainsk answer is asked WITH English (the request of the Lexin
// translation worker) and handed to onUkrainianResponse (the caller keeps it in the Lexin response cache, so the
// translation worker of the same job reads it instead of asking Lexin again). This check itself reads the answer
// without the English (B-*) nodes - exactly what it read before (compared on ta / lys / vare / merke / ta vare på:
// the same nodes, only the B-* ones added).
export type LexinCheckOptions = { onUkrainianResponse?: (data: unknown) => Promise<void> };

function withoutEnglish(text: string): string {
  try {
    const data = JSON.parse(text);
    if (!data || typeof data !== 'object' || !Array.isArray((data as any).result)) return text;
    const result = (data as any).result.map((section: unknown) => Array.isArray(section)
      ? section.filter((n: any) => !String(n?.type ?? '').startsWith('B-')) : section);
    return JSON.stringify({ ...(data as any), result });
  } catch {
    return text;
  }
}

export async function checkLexinLive(
  lemma: string,
  displayForm: string,
  // D10 15.10.2026 (step B): card part of speech; optional, additive.
  pos?: string | null,
  options: LexinCheckOptions = {},
): Promise<PosScopedLookup> {
  const query = lemma || displayForm;
  const encoded = encodeURIComponent(query);
  // C-1201-13 / C-1201-16: words counted by spaces. getTokens drops one-letter words, so "i dag" counted as one token
  // and the word "i" as none (its own entry was a usage signal); now "i" is a single word like any other and
  // "i dag" a multiword unit
  const isMultiword = normalizeForMatch(query).split(/\s+/).filter(Boolean).length > 1;
  const isSingleToken = !isMultiword;

  // C-1117-17: with English (includeEngLang=1), as the translation worker asks; read below without the B-* nodes
  const uaUrl = `https://editorportal.oslomet.no/api/v1/findwords?searchWord=${encoded}&lang=bokm%C3%A5l-ukrainsk&page=1&selectLang=bokm%C3%A5l-ukrainsk&includeEngLang=1`;

  const noUrl = `https://editorportal.oslomet.no/api/v1/findwords?searchWord=${encoded}&lang=bokm%C3%A5l-bokm%C3%A5l&page=1&selectLang=bokm%C3%A5l-bokm%C3%A5l&includeEngLang=0`;

  const urls = [uaUrl, noUrl];
  const errors: string[] = [];
  // D10 (step B): a hit whose category is not the card POS is kept, and the
  // other Lexin dictionary is still asked; the first POS match wins.
  let posFallback: PosScopedLookup | null = null;
  // C-1116-19: the senses of the bokmål-ukrainsk answer (the one with Ukrainian definitions and translations)
  let lexinSenses: SourceSense[] = [];
  let nobIdioms: SourceSense[] = [];
  // C-1116-19 / C-1201-13: a multiword unit that Lexin gives as an idiom inside another entry ("ta vare på" in the
  // entry "vare": E-idi "ta vare på (ta hånd om, passe)"). The idiom text equals the query once its gloss in brackets
  // is split off, and it carries its own gloss: a registered sub-entry of the expression (as a NAOB uttrykk), rank 5
  // (was a usage signal, rank 3). Its records keep the parent entry, the idiom text and the gloss.
  const registeredIdiom = (): PosScopedLookup | null => {
    const ukrIdioms = lexinSenses.filter((s) => s.kind === 'idiom');
    const idioms = ukrIdioms.length ? ukrIdioms : nobIdioms;
    if (!isMultiword || !idioms.length) return null;
    const parents = [...new Set(idioms.map((s) => s.entry_id))].join(', ') + (ukrIdioms.length ? '' : ' (nob-nob)');
    return {
      source: 'Lexin', checked: true, found: true, quality: 'registered_entry',
      registered_entry: true, whole_unit_match: true, component_match: false, usage_match: false,
      urls, evidence_label: `Lexin OsloMet: registered idiom inside entry ${parents}`,
      // C-1201-17b: an idiom of the bokmål-bokmål answer brings its own record (text + gloss) - the AI gets the
      // dictionary explanation of the expression, not only the confirmation
      ...(ukrIdioms.length ? {} : { senses: nobIdioms.slice(0, 6) }),
      pos_scope: posScope(pos, [], null),
    } as PosScopedLookup;
  };
  // C-1201-17b: the records a hit brings itself (the idioms of the bokmål-bokmål answer) are kept beside the Ukrainian ones
  const attach = <T extends PosScopedLookup>(r: T): T => {
    const own = (((r as any).senses ?? []) as SourceSense[]).filter((s) => !lexinSenses.includes(s));
    const all = [...lexinSenses, ...own];
    return all.length ? { ...r, senses: all } : r;
  };

  for (const [url, label] of [
    [uaUrl, 'nob-ukr'],
    [noUrl, 'nob-nob'],
  ] as [string, string][]) {
    try {
      const fetched = await fetchLexinText(url);

      if (!fetched || fetched.length < 5 || fetched === '[]' || fetched === '{}') {
        continue;
      }
      // C-1117-17: the full Ukrainian answer goes to the cache; this check reads it without the English nodes
      let text = fetched;
      if (label === 'nob-ukr') {
        if (options.onUkrainianResponse) {
          try { await options.onUkrainianResponse(JSON.parse(fetched)); } catch { /* the cache never breaks the check */ }
        }
        text = withoutEnglish(fetched);
      }

      let hasExactLemmaEntry = false;
      let hasExactTextMatch = false;
      let translationUa: string | null = null;
      const lemmaCategories = new Set<string>();

      try {
        const data = JSON.parse(text);
        if (label === 'nob-ukr') { try { lexinSenses = parseLexinSenses(data, query).slice(0, 12); } catch { lexinSenses = []; } }
        // C-1201-16: the idioms of the bokmål-bokmål answer (N-idi) also confirm the unit - an empty Ukrainian answer
        // lost them. Read for the registered idiom only; the sense records stay those of the Ukrainian answer.
        else { try { nobIdioms = parseLexinSenses(data, query).filter((s) => s.kind === 'idiom'); } catch { nobIdioms = []; } }
        const result =
          data?.result ??
          data?.results ??
          data?.data ??
          data?.words ??
          data;

        const items = Array.isArray(result) ? result : [];
        const normalizedQuery = normalizeForMatch(query);

        for (const group of items) {
          const entries = Array.isArray(group) ? group : [group];

          // D10 (step B): category (E-kat, N-kat...) of the entries whose
          // lemma is exactly the query, per entry id inside the group.
          const exactIds = new Set<string>();
          for (const entry of entries) {
            const e = entry as Record<string, unknown> | null;
            // C-1116-15: E-lem or N-lem; "~" (Lexin service mark) removed for the comparison only
            if (!e || typeof e !== 'object' || !isLexinLemmaType(e.type)) continue;
            if (lexinLemmaKey(e.text) === lexinLemmaKey(query)) exactIds.add(String(e.id ?? ''));
          }
          for (const entry of entries) {
            const e = entry as Record<string, unknown> | null;
            // C-1201-05: only the Norwegian category nodes (E-kat, N-kat). "-kat$" also took Ukr-kat ("сполучник" =
            // conjunction AND subjunction) and B-kat (English "conjunction" for a subjunksjon entry), so a subjunction entry
            // also counted as "conjunction" (bare: a false conjunction card, job 087f2713).
            if (!e || typeof e !== 'object' || !LEXIN_NORWEGIAN_CATEGORY_TYPES.has(String(e.type ?? ''))) continue;
            if (!exactIds.has(String(e.id ?? ''))) continue;
            const category = String(e.text ?? '').trim();
            if (category) lemmaCategories.add(category);
          }

          let groupExactLemma = false;

          for (const entry of entries) {
            if (!entry || typeof entry !== 'object') continue;

            const e = entry as Record<string, string>;
            const entryText = normalizeForMatch(e.text ?? '');

            // C-1116-15: E-lem or N-lem; "~" removed for the comparison only
            if (isLexinLemmaType(e.type)) {
              if (lexinLemmaKey(e.text) === lexinLemmaKey(query)) {
                groupExactLemma = true;
                hasExactLemmaEntry = true;
              }
            }

            if (entryText === normalizedQuery) {
              hasExactTextMatch = true;
            }

            if (groupExactLemma && (e.type === 'E-ukr' || e.type === 'ukr')) {
              translationUa = e.text ?? e.value ?? null;
            }
          }
        }
      } catch {
        hasExactTextMatch = containsExactPhrase(
          normalizeForMatch(text),
          query,
        );
      }

      if (hasExactLemmaEntry) {
        const uaNote = translationUa
          ? ` | UA: ${translationUa.slice(0, 50)}`
          : '';

        const lemmaHit: PosScopedLookup = {
          source: 'Lexin',
          checked: true,
          found: true,
          // C-1201-13 (decided 02.12.2026): Lexin's own entry of the WHOLE multiword unit is a registered entry of
          // the expression (as an Ordbøkene article / NAOB uttrykk), not a usage signal: rank 5, so an expression
          // confirmed only by Lexin gets its catalog row and enrichment. Anything else is unchanged.
          quality: isMultiword ? 'registered_entry' : 'learner_dictionary',
          registered_entry: true,
          whole_unit_match: true,
          component_match: false,
          usage_match: false,
          urls: [url],
          evidence_label: isMultiword
            ? `Lexin OsloMet (${label}): own entry of the whole multiword unit${uaNote}`
            : `Lexin OsloMet (${label}): exact lemma entry found${uaNote}`,
          raw_preview: preview(text.slice(0, 500)),
          pos_scope: posScope(pos, lemmaCategories, `lexin_${label}_category`),
        };
        if (!pos || lemmaHit.pos_scope?.pos_match === 'match') return attach(lemmaHit);
        if (!posFallback || posFallback.registered_entry === false) posFallback = lemmaHit;
        continue;
      }

      if (hasExactTextMatch) {
        // C-1201-13: a registered idiom of the whole unit outranks the same text found elsewhere in the answer
        const idiomHit = registeredIdiom();
        if (idiomHit) return attach(idiomHit);
        const textHit: PosScopedLookup = {
          source: 'Lexin',
          checked: true,
          found: true,
          quality: 'learner_dictionary',
          registered_entry: false,
          whole_unit_match: false,
          component_match: false,
          usage_match: true,
          urls: [url],
          evidence_label: `Lexin OsloMet (${label}): exact text learner/usage signal found`,
          raw_preview: preview(text.slice(0, 500)),
          pos_scope: posScope(pos, [], null),
        };
        // C-1201-16: a multiword text hit waits for the other Lexin dictionary (its entry or idiom may confirm the unit)
        if (!pos && !isMultiword) return attach(textHit);
        if (!posFallback) posFallback = textHit;
        continue;
      }
    } catch (e) {
      errors.push(`${label}: ${e instanceof Error ? e.message : String(e)}`);
    }
  }

  // C-1201-13: a usage-only fallback gives way to a registered idiom of the whole unit
  if (posFallback?.registered_entry !== true) {
    const idiomHit = registeredIdiom();
    if (idiomHit) return attach(idiomHit);
  }
  // C-1206-03: one of the two Lexin dictionaries not read (any error: HTTP, timeout, network, parse) and no exact hit in
  // the other -> the check is unfinished, never "no match" and never only the weaker fallback (usage signal / entry of
  // another part of speech): the unread dictionary may hold the entry. Before: "no match" unless every error said
  // HTTP / abort, and the fallback was returned even with an unread dictionary.
  if (errors.length > 0) {
    return {
      source: 'Lexin',
      checked: true,
      found: null,
      quality: 'error',
      registered_entry: false,
      whole_unit_match: false,
      component_match: false,
      usage_match: false,
      urls,
      evidence_label: 'Lexin unavailable',
      error: errors.slice(0, 3).join(' | '),
    };
  }
  if (posFallback) return attach(posFallback);

  return makeLookup(
    'Lexin',
    false,
    'not_found',
    false,
    false,
    false,
    false,
    urls,
    'Lexin: no match found',
    '',
  );
}

async function fetchLexinText(url: string): Promise<string> {
  const res = await fetchWithTimeout(url, {
    method: 'GET',
    headers: {
      Accept: 'application/json, text/plain, */*',
      'Accept-Language': 'uk-UA,uk;q=0.9,en-US;q=0.8,en;q=0.7',
      Origin: 'https://lexin.oslomet.no',
      Referer: 'https://lexin.oslomet.no/',
      'Cache-Control': 'no-cache',
      'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
    },
  });

  if (!res.ok) {
    const body = await res.text().catch(() => '');
    throw new Error(`Lexin HTTP ${res.status}: ${body.slice(0, 200)}`);
  }

  return await res.text();
}