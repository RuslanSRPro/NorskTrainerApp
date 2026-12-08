import { sameNaobExpression } from '../ai-enrichment-worker/expression-quality.ts';
import { naobUsageRecords, type ExpressionUsageRecord } from '../_shared/expression-source-usage.ts';
import { fetchOrLoadNaobArticle } from '../_shared/naob-structure-core.ts';
import { naobSnapshot } from '../_shared/naob-snapshot.ts';
import { expressionParentQueries, naobMeaningHeadRecords } from '../_shared/naob-expression-heads.ts';
import { parseNaobSearch, parseNaobArticle } from '../_shared/d10-naob-forms.ts';
import { fetchText } from '../verification/adapters/shared.ts';

// Old glosses locate candidate pages only. Confirmation uses the refreshed page.
// C-1123-24 (query 697: "gjøre seg godt av / klar / til gode" NAOB checks failed with "HTTP 404"): a NAOB search that
// answers 404 means "no hits", not a failed check - the search reads as an empty page (no candidates) and the proof
// goes on. Every other HTTP status / network error stays an error, as before.
export async function naobSearchOrEmpty(search: (url: string) => Promise<string>, url: string): Promise<string> {
  try { return await search(url); }
  catch (e) { if (e instanceof Error && /^HTTP 404$/.test(e.message)) return ''; throw e; }
}

// C-1204-04 (query 960: all 15 failed NAOB expression checks since 02.12 were NAOB_EXPRESSION_CANDIDATES_AMBIGUOUS -
// "gå igjennom", "ta noe for seg", "se for seg", "være stemt for" ...): more than 4 candidate articles made the check
// fail after 3 identical attempts, and a failed check was then read as "not in the dictionary". The candidates are now
// ordered - the slugs already bound to this expression first, then the article of its head word (gå_1 for
// "gå igjennom"), then the rest - and the first MAX_NAOB_PROOF_SLUGS are proved by their own anchored unit as before.
// Candidates past the limit are not read; when none of the read ones proves the expression the normal NAOB check runs.
export { MAX_NAOB_PROOF_SLUGS, orderNaobProofSlugs } from './naob-proof-slugs.ts';
import { orderNaobProofSlugs, orderNaobProofCandidates } from './naob-proof-slugs.ts';

// C-1207-01b (decided 07.12.2026): the NAOB search of a head word is read once per analysis (rule D15: within one analysis
// the same fresh answer of a source for every consumer). private.naob_search_listing_v1 keeps the parsed answer - the
// listing (address, headword, part of speech) or the article NAOB answered with directly - and its time; an answer
// fetched since the job start is reused, an older one is fetched again. A failed read or write of that store only costs
// one more request: the search itself decides, a failed search still fails as before (naobSearchOrEmpty).
export type NaobHeadWordAnswer = { direct: { headword: string; pos: string | null } | null;
  entries: Array<{ slug: string; headword: string; pos: string }> };
export async function naobHeadWordAnswer(db: any, parent: string, freshSince: string,
  search: (url: string) => Promise<string>): Promise<NaobHeadWordAnswer> {
  try {
    const { data, error } = await db.rpc('d10_naob_search_listing_get_v1', { p_query: parent, p_fresh_since: freshSince });
    if (!error && data && typeof data === 'object' && Array.isArray(data.entries)) return data as NaobHeadWordAnswer;
  } catch { /* no store: fetch */ }
  const html = await naobSearchOrEmpty(search, `https://naob.no/s%C3%B8k?q=${encodeURIComponent(parent)}`);
  const article = parseNaobArticle(html);
  const answer: NaobHeadWordAnswer = {
    direct: article.status === 'ok' && article.headword ? { headword: article.headword, pos: article.pos ?? null } : null,
    entries: parseNaobSearch(html).entries,
  };
  try {
    const { error } = await db.rpc('d10_naob_search_listing_put_v1', { p_query: parent, p_answer: answer });
    if (error) console.warn('[naob-proof] search answer not stored', parent, error.message ?? error);
  } catch { /* no store */ }
  return answer;
}

// C-1207-01b: the expression's own article found again (fresh snapshot, own anchor) -> ITS rows on other addresses that
// the latest publication there no longer reproduces are marked superseded. Other expressions and rows still reproduced
// elsewhere stay. A failed mark changes no answer (those rows are already no generation basis: d10_naob_current_glosses_v1).
export async function supersedeMovedExpressionRows(db: any, expression: string, records: Array<{ slug?: string;
  source_html_sha256?: string }>): Promise<void> {
  const bare = expression.trim().replace(/^å\s+/i, '');
  const found = [...new Map(records.filter((r) => r.slug && r.source_html_sha256)
    .map((r) => [`${r.slug}|${r.source_html_sha256}`, r])).values()];
  for (const r of found) {
    try {
      const { error } = await db.rpc('d10_naob_supersede_expression_rows_v1', {
        p_forms: [bare, 'å ' + bare], p_found_slug: r.slug, p_found_sha: r.source_html_sha256 });
      if (error) console.warn('[naob-proof] moved rows not marked', expression, r.slug, error.message ?? error);
    } catch (e) { console.warn('[naob-proof] moved rows not marked', expression, r.slug, String(e)); }
  }
}

export async function refreshNaobExpressionProof(db: any, expression: string, jobId: string, knownSlugs: string[] = [], parentSearch: (url:string)=>Promise<string> = fetchText) {
  const { data: job, error: jobError } = await db.from('lexeme_processing_jobs')
    .select('created_at').eq('id', jobId).single();
  if (jobError || !job?.created_at) throw new Error('NAOB_AUDIT_START_READ_FAILED');
  const bare = expression.trim().replace(/^å\s+/i, '');
  const slugs = new Set<string>(knownSlugs);
  for (const form of [bare, 'å ' + bare]) {
    const pattern = form.replace(/[\\%_]/g, c => '\\' + c);
    const { data, error } = await db.from('naob_expression_glosses')
      .select('naob_slug').ilike('expression_lemma', pattern).limit(20);
    if (error) throw new Error('NAOB_EXPRESSION_CANDIDATES_READ_FAILED');
    for (const row of data ?? []) slugs.add(row.naob_slug);
  }
  // Candidate discovery is not proof: each page still must be refreshed and match its own anchored unit.
  // C-1207-01 (decided 07.12.2026): the head word's current articles are always looked up, not only when no stored
  // gloss names a page. A stored address is not a lasting identifier: after a renumbering the old row (fare_2 for
  // «fare feil») pointed to another article and blocked the search, so the article that now holds the expression
  // (fare_1) was never read. The stored addresses stay candidates (ranked first, orderNaobProofSlugs).
  // C-1207-01b: one NAOB search per head word per analysis - the answer of the first expression is reused by the others
  // of the same analysis (naobHeadWordAnswer); the choice of the article stays per expression (below).
  // C-1207-01c (query 1021: «gå som på egg» is an uttrykk of the noun egg_1): every own article of a head word, any part
  // of speech - the page still counts only with the expression's own anchored unit in a fresh snapshot. Was: verbs and
  // adjectives only. Order, not a filter: nouns, verbs, adjectives of all head words first, then the other parts of
  // speech (som, på ...), so the read limit (orderNaobProofSlugs) is not spent on function words.
  const fromSearch: Array<{ slug: string; pos: string | null }> = [];
  for (const parent of expressionParentQueries(expression)) {
    const answer = await naobHeadWordAnswer(db, parent, job.created_at, parentSearch);
    if (answer.direct && answer.direct.headword === parent) { fromSearch.push({ slug: parent, pos: answer.direct.pos }); continue; }
    const own = answer.entries.filter(e => e.headword === parent);
    const candidates = own.length ? own : answer.entries.length <= 4 ? answer.entries : [];
    for (const entry of candidates) fromSearch.push({ slug: entry.slug, pos: entry.pos });
  }
  const contentPos = (pos: string | null) => /\b(substantiv|verb|adjektiv)\b/.test(pos ?? '');
  const searchOrdered = [...fromSearch.filter(c => contentPos(c.pos)), ...fromSearch.filter(c => !contentPos(c.pos))].map(c => c.slug);
  // C-1207-04 (decided 07.12.2026, review of the chain): a negative after a search known to be incomplete is not a
  // complete check (D73). Order: the addresses whose CURRENT publication holds this expression, then the head words'
  // articles (content words first), then the stored addresses (old rows, prior evidence - they may point to another
  // article after a renumbering; before they came first and could use up the read limit). The candidates are read in
  // portions of MAX_NAOB_PROOF_SLUGS per attempt; the addresses already read in this analysis are skipped (progress per
  // job and expression). Nothing proven and candidates left -> { incomplete } (the check is retried and continues
  // there; after the attempts SOURCE_CHECK_INCOMPLETE), never a negative registration.
  const stored = [...slugs];
  let currentSlugs: string[] = [];
  try {
    const { data: cur, error: curError } = await db.rpc('d10_naob_current_glosses_v1', {
      p_lemmas: [bare, 'å ' + bare], p_slugs: null, p_gloss_type: null, p_with_link: false, p_limit: 50 });
    if (!curError && Array.isArray(cur)) currentSlugs = [...new Set(cur.map((r: any) => String(r.naob_slug ?? '')).filter(Boolean))];
  } catch { /* the order only */ }
  const progressKey = bare.toLowerCase();
  let readBefore: string[] = [];
  try {
    const { data: prev, error: prevError } = await db.rpc('d10_naob_proof_progress_get_v1', { p_job_id: jobId, p_key: progressKey });
    if (!prevError && Array.isArray(prev)) readBefore = prev.map(String);
  } catch { /* start from the first portion */ }
  const ordered = orderNaobProofCandidates({ current: currentSlugs, search: searchOrdered, stored }, readBefore);
  slugs.clear();
  for (const slug of ordered.slugs) slugs.add(slug);
  const records: any[] = [];
  const usage: ExpressionUsageRecord[] = [];
  for (const slug of slugs) {
    const { data: refresh, error: refreshError } = await db.functions.invoke('naob-structure-extractor', {
      body: { expression_lemma: bare, naob_slug: slug, fresh_since: job.created_at, update_catalog: false },
    });
    if (refreshError || refresh?.ok === false) throw new Error('NAOB_EXPRESSION_REFRESH_FAILED');
    const { data: page, error: pageError } = await db.from('naob_article_cache')
      .select('html,fetched_at,url').eq('normalized_key', slug).single();
    if (pageError || !page?.html || Date.parse(page.fetched_at) < Date.parse(job.created_at)) {
      throw new Error('NAOB_EXPRESSION_FRESH_PAGE_REQUIRED');
    }
    const snapshot = await naobSnapshot(page.html, page.fetched_at);
    usage.push(...naobUsageRecords(page.html,expression,slug,page.url,page.fetched_at,snapshot.source_html_sha256));
    for(const head of naobMeaningHeadRecords(page.html,expression)) records.push({...head,slug,url:page.url,
      source_fetched_at:page.fetched_at,source_html_sha256:snapshot.source_html_sha256});
    const { data: complete, error: publicationError } = await db.rpc('d10_naob_gloss_publication_v1', {
      p_slug: slug, p_fetched_at: page.fetched_at, p_sha256: snapshot.source_html_sha256, p_version: 3,
    });
    if (publicationError) throw new Error('NAOB_PUBLICATION_READ_FAILED');
    if (complete !== true) {
    // Await extraction; the structure worker's background extraction is not a completion signal.
    const { data: extracted, error: extractError } = await db.functions.invoke('naob-synonym-extractor', {
      body: { naob_slug: slug, dry_run: false, prune_stale: false },
    });
    if (extractError || extracted?.ok === false ||
        extracted?.results?.some((r: any) => r.error)) throw new Error('NAOB_EXPRESSION_EXTRACTION_FAILED');

      const { data: published, error: publishedError } = await db.rpc('d10_naob_gloss_publication_v1', {
        p_slug: slug, p_fetched_at: page.fetched_at, p_sha256: snapshot.source_html_sha256, p_version: 3,
      });
      if (publishedError || published !== true) throw new Error('NAOB_PUBLICATION_INCOMPLETE');
    }

    // C-1207-11 (query 1057, «fare feil»): the page was read fresh and its publication is complete. A row of this very
    // address held only by an obsolete «found elsewhere» mark (the expression was once found at another address that later
    // turned into another article) is current again: lifted by the database after it checks the cached snapshot, the
    // current publication, the article identity and the row's own anchor in the page. A failure is retried, never a
    // negative registration (D73).
    const { error: liftError } = await db.rpc('d10_naob_lift_found_elsewhere_v1', {
      p_slug: slug, p_fetched_at: page.fetched_at, p_sha256: snapshot.source_html_sha256, p_forms: [bare, 'å ' + bare] });
    if (liftError) throw new Error('NAOB_STALE_LIFT_FAILED');
    const { data: glosses, error: glossError } = await db.from('naob_expression_glosses')
      .select('expression_lemma,anchor_id,anchor_id_source,source_fetched_at,source_html_sha256,extracted_at')
      .eq('naob_slug', slug).is('stale_at', null).eq('source_html_sha256', snapshot.source_html_sha256)
      .eq('source_fetched_at', page.fetched_at).limit(300);
    if (glossError) throw new Error('NAOB_EXPRESSION_PROOF_READ_FAILED');
    if ((glosses ?? []).length >= 300) throw new Error('NAOB_EXPRESSION_PROOF_TRUNCATED');
    // A concurrent refresh must cause a retry, not a false negative registration.
    const { data: current, error: currentError } = await db.from('naob_article_cache')
      .select('html,fetched_at').eq('normalized_key', slug).single();
    if (currentError || !current ||
        current.fetched_at !== page.fetched_at || current.html !== page.html) {
      throw new Error('NAOB_EXPRESSION_SNAPSHOT_CHANGED');
    }
    for (const g of glosses ?? []) {
      if (!sameNaobExpression(g.expression_lemma, expression) || g.anchor_id_source !== 'naob' ||
          !g.anchor_id || !page.html.includes(g.anchor_id)) continue;
      records.push({ slug, url: page.url, anchor_id: g.anchor_id,
        source_fetched_at: g.source_fetched_at, source_html_sha256: g.source_html_sha256,
        extracted_at: g.extracted_at, expression_lemma: g.expression_lemma });
    }
  }
  // C-1207-04: nothing proven in this portion and candidates left -> the next attempt continues with them
  if (!records.length && !usage.length && ordered.unread.length) {
    const read = [...new Set([...readBefore, ...ordered.slugs])];
    try {
      const { error: putError } = await db.rpc('d10_naob_proof_progress_put_v1', { p_job_id: jobId, p_key: progressKey, p_read: read });
      if (putError) console.warn('[naob-proof] progress not stored', expression, putError.message ?? putError);
    } catch (e) { console.warn('[naob-proof] progress not stored', expression, String(e)); }
    return { incomplete: true as const, read_slugs: read, unread_slugs: ordered.unread };
  }
  // Whole-phrase search only locates candidate articles. Up to three real pages
  // are read through the same fresh-cache loader, without Edge->Edge calls.
  if (!records.length && !usage.length) {
    const listing=parseNaobSearch(await naobSearchOrEmpty(parentSearch,`https://naob.no/s%C3%B8k?q=${encodeURIComponent(bare)}`));
    for(const entry of listing.entries.filter(e=>!slugs.has(e.slug)).slice(0,3)) {
      const loaded=await fetchOrLoadNaobArticle({supabase:db,naobSlug:entry.slug,forceRefresh:false,freshSince:job.created_at});
      const {data:page,error}=await db.from('naob_article_cache').select('html,url,fetched_at')
        .eq('normalized_key',entry.slug).single();
      if(error||!page?.html||page.html!==loaded.html||Date.parse(page.fetched_at)<Date.parse(job.created_at))
        throw new Error('NAOB_USAGE_SNAPSHOT_CHANGED');
      const snapshot=await naobSnapshot(page.html,page.fetched_at);
      usage.push(...naobUsageRecords(page.html,expression,entry.slug,page.url,page.fetched_at,snapshot.source_html_sha256));
      if(usage.length)break;
    }
  }
  if (records.length) await supersedeMovedExpressionRows(db, expression, records);
  return records.length ? { slugs: [...new Set(records.map(r => r.slug))],
    url: records[0].url, records } : usage.length ? {slugs:[...new Set(usage.map(r=>r.source_id))],url:usage[0].url,records:[],usage_records:usage,proof_kind:"usage" as const} : null;
}
