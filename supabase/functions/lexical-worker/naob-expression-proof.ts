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
export const MAX_NAOB_PROOF_SLUGS = 4;
export function orderNaobProofSlugs(slugs: Iterable<string>, knownSlugs: readonly string[], expression: string,
  max = MAX_NAOB_PROOF_SLUGS): { slugs: string[]; skipped: string[] } {
  const head = expression.trim().replace(/^å\s+/i, '').split(/\s+/)[0]?.toLowerCase() ?? '';
  const known = new Set(knownSlugs);
  const rank = (slug: string) => known.has(slug) ? 0 : slug.toLowerCase().replace(/_\d+$/, '') === head ? 1 : 2;
  const all = [...new Set(slugs)].map((slug, index) => ({ slug, index }))
    .sort((a, b) => rank(a.slug) - rank(b.slug) || a.index - b.index).map((x) => x.slug);
  return { slugs: all.slice(0, max), skipped: all.slice(max) };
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
  if (!slugs.size) for (const parent of expressionParentQueries(expression)) {
    const html=await naobSearchOrEmpty(parentSearch,`https://naob.no/s%C3%B8k?q=${encodeURIComponent(parent)}`);
    const article=parseNaobArticle(html);
    if(article.status==='ok'&&article.headword===parent&&['verb','adjektiv'].includes(article.pos??'')) {slugs.add(parent);continue;}
    const listing=parseNaobSearch(html);
    const own=listing.entries.filter(e=>e.headword===parent&&['verb','adjektiv'].includes(e.pos??''));
    const candidates=own.length?own:listing.entries.length<=4?listing.entries.filter(e=>['verb','adjektiv'].includes(e.pos??'')):[];
    for(const entry of candidates) slugs.add(entry.slug);
  }
  // C-1204-04: no longer a failure; the most relevant candidates are read (see orderNaobProofSlugs)
  const ordered = orderNaobProofSlugs(slugs, knownSlugs, expression);
  if (ordered.skipped.length) console.warn('[naob-proof] candidates past the limit not read', expression, ordered.skipped);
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
  return records.length ? { slugs: [...new Set(records.map(r => r.slug))],
    url: records[0].url, records } : usage.length ? {slugs:[...new Set(usage.map(r=>r.source_id))],url:usage[0].url,records:[],usage_records:usage,proof_kind:"usage" as const} : null;
}
