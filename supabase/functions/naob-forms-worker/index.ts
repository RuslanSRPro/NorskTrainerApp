import { sourceFetch, sourceHandler, throwIfSourceDeferred, isSourceDeferred } from '../_shared/source-request.ts';
// naob-forms-worker (D10 16.10.2026, agreed: "если нет форм в Ordbøkene то
// смотреть в НАОБ"; 24.10.2026: division by NAOB articles)
//
// Default mode (forms chain), for a NOUN card without Ordbøkene forms and
// without forms built from a compound head:
//   * the card is bound to a NAOB article (division, see below) -> the forms
//     of THAT article only;
//   * otherwise: NAOB search -> articles "substantiv" with this headword ->
//     forms if all articles with forms agree, else "for review".
//   Forms go to lexeme_naob_forms_v1 (d10_publish_naob_forms_v1);
//   lexeme_form_display_v2 is not touched.
//   D10 26.10.2026 (agreed): also VERB and ADJECTIVE cards (NAOB articles
//   "verb" / "adjektiv"), same rule: all articles with forms agree (R8) ->
//   forms, else "for review". Built forms (presens, bestemt form, bestemt
//   superlativ) are marked with their rule (withDerivedNaobForms).
//   Division (mode "split") stays for nouns only.
//
// Mode "split" (job-orchestrator, before the enrichment chains), for the
// nouns of a job without an Ordbøkene article: the NAOB articles are
// divided with THE SAME rule as Ordbøkene homographs (decideHomographs):
//   lowest article -> the main card; own forms + own meaning -> own card
//   (II, III...), added to the job; same forms -> one card (R8); no own
//   forms / no own meaning / same meaning -> no card, "for review".
//
// A NAOB outage throws for that word only: not decided now, never wrongly.
//
// Body: { lexemeIds: string[] }  or  { mode: 'split', jobId: string }

import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import {
  hasInternalSecretApiKey,
  hasInternalServiceAuthorization,
} from '../_shared/authoritative-morphology-v2/internal-authorization.ts';
import {
  decideNaobForms,
  inflectedFormCount,
  NAOB_POS_OF_CARD,
  withDerivedNaobForms,
  normalizeWord,
  parseNaobArticle,
  parseNaobSearch,
  planNaobHomographs,
  slugNumber,
  type NaobArticle,
} from '../_shared/d10-naob-forms.ts';
// C-1207-01 (decided 07.12.2026): a NAOB address with a homograph number is not a lasting identifier of an article.
import {
  compareNaobIdentity,
  naobIdentityOf,
  resolveNaobArticle,
  storedIdentityOfDecision,
  type NaobIdentity,
} from '../_shared/naob-article-identity.ts';

const WORKER_NAME = 'naob-forms-worker';
const MAX_LEXEMES = 25;
const MAX_ARTICLES = 4;
const FETCH_TIMEOUT_MS = 8_000;
const TIME_BUDGET_MS = 40_000;
// split mode runs inside the orchestrator call (45 s budget of the supervisor)
const SPLIT_LEXEMES_PER_CALL = 2;
const SPLIT_TIME_BUDGET_MS = 20_000;
const ALLOWED_POS = new Set(['noun', 'verb', 'adjective']);
// division by NAOB articles (mode "split"): nouns only, as before
const SPLIT_POS = new Set(['noun']);
const NAOB = 'https://naob.no';

type Supa = ReturnType<typeof createClient<any>>;
type FetchLike = (input: string, init?: RequestInit) => Promise<Response>;

export type LexemeResult = {
  lexemeId: string;
  lemma?: string;
  status: string;
  detail?: unknown;
};

export async function fetchNaobPage(url: string, fetchImpl: FetchLike = sourceFetch): Promise<string> {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), FETCH_TIMEOUT_MS);
  try {
    const response = await fetchImpl(url, {
      headers: { Accept: 'text/html,application/xhtml+xml' }, signal: controller.signal,
    });
    if (!response.ok) throw new Error(`NAOB returned HTTP ${response.status} for ${url}`);
    return await response.text();
  } finally {
    clearTimeout(timer);
  }
}

const pause = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms));

async function hasOtherForms(supabase: Supa, lexemeId: string): Promise<string | null> {
  const { count: ownRows, error: ownError } = await supabase
    .from('lexeme_form_display_v2').select('form_key', { count: 'exact', head: true })
    .eq('lexeme_id', lexemeId);
  if (ownError) throw new Error(`OWN_FORMS_LOAD_FAILED:${ownError.message}`);
  if ((ownRows ?? 0) > 0) return 'own_forms';
  const { count: headRows, error: headError } = await supabase
    .from('lexeme_compound_head_forms_v1').select('form_key', { count: 'exact', head: true })
    .eq('lexeme_id', lexemeId);
  if (headError) throw new Error(`COMPOUND_FORMS_LOAD_FAILED:${headError.message}`);
  if ((headRows ?? 0) > 0) return 'compound_forms';
  return null;
}

type Loaded =
  | { status: 'ok'; searchUrl: string; parsed: Array<{ slug: string; article: NaobArticle; identity?: NaobIdentity | null }> }
  | { status: 'none'; searchUrl: string }
  | { status: 'review'; reason: string; detail: unknown };

// NAOB search + every article "substantiv" with exactly this headword.
// D10 25.10.2026: exported for the Read mode preview (same rule, read only).
export async function loadNaobNounArticles(lemma: string, fetchImpl: FetchLike): Promise<Loaded> {
  return await loadNaobArticles(lemma, 'substantiv', fetchImpl);
}

// D10 26.10.2026: the same for any NAOB part of speech ("verb", "adjektiv").
export async function loadNaobArticles(lemma: string, naobPos: string, fetchImpl: FetchLike): Promise<Loaded> {
  const searchUrl = `${NAOB}/s%C3%B8k?q=${encodeURIComponent(lemma)}`;
  const listing = parseNaobSearch(await fetchNaobPage(searchUrl, fetchImpl));
  const slugs = listing.entries
    .filter((e) => e.headword === lemma && e.pos === naobPos)
    .map((e) => e.slug);
  if (!slugs.length) return { status: 'none', searchUrl };
  if (listing.total !== null && listing.shown !== null && listing.total > listing.shown) {
    return { status: 'review', reason: 'naob_listing_incomplete', detail: { searchUrl, shown: listing.shown, total: listing.total } };
  }
  if (slugs.length > MAX_ARTICLES) {
    return { status: 'review', reason: 'naob_too_many_articles', detail: { searchUrl, slugs } };
  }
  const parsed: Array<{ slug: string; article: NaobArticle; identity: NaobIdentity | null }> = [];
  for (const slug of slugs) {
    await pause(150);
    const html = await fetchNaobPage(`${NAOB}/ordbok/${slug}`, fetchImpl);
    // C-1207-01: the identity (headword, part of speech, own definitions, anchors) of each candidate article
    parsed.push({ slug, article: parseNaobArticle(html), identity: naobIdentityOf(html) });
  }
  return { status: 'ok', searchUrl, parsed };
}

async function publishArticleForms(supabase: Supa, lexemeId: string, slug: string, article: NaobArticle,
  extra: Record<string, unknown>): Promise<{ rows?: number; error?: string }> {
  if (article.status !== 'ok' || inflectedFormCount(article) === 0) return { error: 'NO_FORMS_IN_ARTICLE' };
  const { data, error } = await supabase.rpc('d10_publish_naob_forms_v1', {
    p_lexeme_id: lexemeId,
    p_forms: withDerivedNaobForms(article.headword ?? '', article.pos ?? '', article.forms)
      .map((f) => ({ ...f, accepted_articles: article.articles })),
    p_evidence: {
      rule: 'd10_naob_boeyning_v1', article_urls: [`${NAOB}/ordbok/${slug}`],
      naob_slugs: [slug], genus: article.genus, ...extra,
    },
  });
  if (error) return { error: error.message };
  return { rows: Number(data ?? 0) };
}

async function bindingOf(supabase: Supa, lexemeId: string): Promise<{ slug: string; definition: string | null } | null> {
  const { data, error } = await supabase.rpc('d10_naob_card_binding_v1', { p_lexeme_id: lexemeId });
  if (error) throw new Error(`NAOB_BINDING_LOAD_FAILED:${error.message}`);
  const row = Array.isArray(data) ? data[0] : null;
  return row?.slug ? { slug: String(row.slug), definition: row.definition ?? null } : null;
}

// --------------------------------------------------------------------------
// Default mode (forms chain)
// --------------------------------------------------------------------------
export async function processLexeme(
  supabase: Supa,
  lexeme: { id: string; lemma: string; pos: string },
  fetchImpl: FetchLike = sourceFetch,
): Promise<LexemeResult> {
  const base = { lexemeId: lexeme.id, lemma: lexeme.lemma };
  if (!ALLOWED_POS.has(lexeme.pos)) return { ...base, status: 'pos_not_supported' };

  const other = await hasOtherForms(supabase, lexeme.id);
  if (other) return { ...base, status: other };

  const lemma = normalizeWord(lexeme.lemma);
  if (!lemma || /\s/.test(lemma)) return { ...base, status: 'not_single_word' };

  const naobPos = NAOB_POS_OF_CARD[lexeme.pos];

  // D10 24.10.2026: a card bound to a NAOB article takes only its forms.
  const binding = await bindingOf(supabase, lexeme.id);
  if (binding) {
    const html = await fetchNaobPage(`${NAOB}/ordbok/${binding.slug}`, fetchImpl);
    const article = parseNaobArticle(html);
    if (article.headword !== lemma || article.pos !== naobPos) {
      // C-1207-01: another article under the bound address (proven: headword / part of speech) - listed as a problem;
      // the forms already published stay, nothing is taken from the other article
      await recordIdentityRecheck(supabase, lexeme.id, 'bound_forms', binding.slug, 'identity_incompatible',
        { headword: article.headword, pos: article.pos, expected: { headword: lemma, pos: naobPos } }, null);
      return { ...base, status: 'naob_bound_article_changed', detail: { slug: binding.slug } };
    }
    // C-1207-01: same headword and part of speech is not yet the same article (two nouns may swap numbers): the
    // card's own stored definition must still be there. Not found -> undetermined: no forms from this page, problem.
    // C-1207-04 (review of the chain): nothing of its own stored is undetermined too - an open question, the forms
    // already published stay, no new forms from an unchecked article (was: published as before).
    const identity = compareNaobIdentity(
      { headword: lemma, pos_bases: [lexeme.pos], definition: binding.definition }, naobIdentityOf(html));
    if (identity.verdict !== 'article_updated') {
      await recordIdentityRecheck(supabase, lexeme.id, 'bound_forms', binding.slug, identity.verdict,
        { reasons: identity.reasons }, null);
      return { ...base, status: 'naob_bound_article_identity_undetermined', detail: { slug: binding.slug, ...identity } };
    }
    await closeIdentityRecheck(supabase, lexeme.id, 'bound_forms', binding.slug, { slug: binding.slug, ...identity });
    const published = await publishArticleForms(supabase, lexeme.id, binding.slug, article, { bound: true });
    if (published.error === 'NO_FORMS_IN_ARTICLE') return { ...base, status: 'naob_no_forms', detail: { slug: binding.slug } };
    if (published.error) return { ...base, status: 'publish_refused', detail: published.error };
    return { ...base, status: 'naob_forms', detail: { rows: published.rows, slugs: [binding.slug], bound: true } };
  }

  const loaded = await loadNaobArticles(lemma, naobPos, fetchImpl);
  if (loaded.status === 'none') return { ...base, status: 'no_naob_article_of_pos' };
  if (loaded.status === 'review') return await review(supabase, base, loaded.reason, loaded.detail);
  const { searchUrl, parsed } = loaded;

  const decision = decideNaobForms(lemma, parsed, naobPos);
  if (decision.status === 'no_forms') return { ...base, status: 'naob_no_forms', detail: { ignored: decision.ignored } };
  if (decision.status === 'review') return await review(supabase, base, decision.reason, decision.detail);

  const evidence = {
    rule: 'd10_naob_boeyning_v1',
    search_url: searchUrl,
    article_urls: decision.used.map((s) => `${NAOB}/ordbok/${s}`),
    naob_slugs: decision.used,
    ignored_slugs: decision.ignored,
    genus: decision.genus,
  };
  const { data: rows, error: publishError } = await supabase.rpc('d10_publish_naob_forms_v1', {
    p_lexeme_id: lexeme.id,
    p_forms: withDerivedNaobForms(lemma, naobPos, decision.forms)
      .map((f) => ({ ...f, accepted_articles: decision.articles })),
    p_evidence: evidence,
  });
  if (publishError) {
    return { ...base, status: 'publish_refused', detail: publishError.message };
  }
  return { ...base, status: 'naob_forms', detail: { rows, slugs: decision.used } };
}

async function review(supabase: Supa, base: { lexemeId: string; lemma?: string }, reason: string, detail: unknown): Promise<LexemeResult> {
  const { error } = await supabase.rpc('d10_record_naob_forms_review_v1', {
    p_lexeme_id: base.lexemeId, p_reason: reason, p_detail: detail ?? {},
  });
  if (error) throw new Error(`REVIEW_WRITE_FAILED:${error.message}`);
  return { ...base, status: 'review', detail: { reason, detail } };
}

// --------------------------------------------------------------------------
// Split mode (job-orchestrator)
// --------------------------------------------------------------------------
export async function processSplit(
  supabase: Supa,
  lexeme: { id: string; lemma: string; pos: string },
  jobId: string | null,
  fetchImpl: FetchLike = sourceFetch,
): Promise<LexemeResult & { added: number }> {
  const base = { lexemeId: lexeme.id, lemma: lexeme.lemma, added: 0 };
  if (!SPLIT_POS.has(lexeme.pos)) return { ...base, status: 'pos_not_supported' };
  const other = await hasOtherForms(supabase, lexeme.id);
  if (other) return { ...base, status: other };
  const lemma = normalizeWord(lexeme.lemma);
  if (!lemma || /\s/.test(lemma)) return { ...base, status: 'not_single_word' };

  const loaded = await loadNaobNounArticles(lemma, fetchImpl);
  if (loaded.status === 'none') return { ...base, status: 'no_naob_article_of_pos' };
  if (loaded.status === 'review') return { ...(await review(supabase, base, loaded.reason, loaded.detail)), added: 0 };

  // C-1207-01: the earlier decisions of this card are matched to the current articles by identity, not by address,
  // before the plan is recorded (a renumbered article must not become a second card II, a main article must not stop
  // the division). An open question holds the division: no new card, no decision, a problem in the list.
  const reconciled = await reconcileNaobDecisions(supabase, lexeme, lemma, loaded.parsed, jobId);
  if (reconciled.hold) {
    return { ...(await review(supabase, base, 'naob_article_identity_recheck', reconciled.detail)), added: 0,
      status: 'naob_identity_recheck' };
  }

  // C-1207-01: "lowest number = main card" decides only articles without a decision. The main card stays bound to its
  // own article wherever NAOB numbers it now; a newly listed article below it is held for review (never the main card).
  const plan = keepDecidedMain(planNaobHomographs(lemma, loaded.parsed), reconciled.decisions);
  const outcome: Array<Record<string, unknown>> = [];
  let added = 0;
  let mainBound = false;
  for (const entry of plan) {
    const definition = entry.article?.definitions.join(' | ') ?? null;
    const { data: cardId, error } = await supabase.rpc('d10_record_naob_homograph_v1', {
      p_main_lexeme_id: lexeme.id, p_slug: entry.slug, p_decision: entry.decision, p_hgno: entry.hgno,
      p_definition: definition,
      p_evidence: { reason: entry.reason, forms: entry.forms, version: 'd10-naob-homographs/v1',
        search_url: loaded.searchUrl, ...(entry.review ? { review: true } : {}) },
      p_job_id: jobId,
    });
    if (error) {
      outcome.push({ slug: entry.slug, decision: entry.decision, error: error.message });
      continue;
    }
    const row: Record<string, unknown> = { slug: entry.slug, decision: entry.decision, reason: entry.reason };
    if ((entry.decision === 'main_article' || entry.decision === 'r9_card') && cardId && entry.article) {
      if (entry.decision === 'main_article') mainBound = true;
      const published = await publishArticleForms(supabase, String(cardId), entry.slug, entry.article,
        { division: entry.decision });
      row.forms = published.error ?? published.rows;
      if (entry.decision === 'r9_card' && jobId) {
        const { data: itemId, error: injectError } = await supabase.rpc('d10_inject_homograph_item_v1', {
          p_job_id: jobId, p_card_lexeme_id: cardId, p_main_lexeme_id: lexeme.id,
        });
        if (injectError) row.inject_error = injectError.message;
        else if (itemId) added += 1;
      }
      row.card = cardId;
    }
    outcome.push(row);
  }
  if (!mainBound && plan.length > 0) {
    // nothing could be bound (all held back): shown for review, no forms
    await review(supabase, base, 'naob_division_no_main_article', outcome);
  }
  return { ...base, added, status: mainBound ? 'naob_divided' : 'naob_division_review', detail: outcome };
}

// --------------------------------------------------------------------------
// C-1207-01: identity of the articles of earlier decisions (R9), problems of an undetermined identity
// --------------------------------------------------------------------------
type DecisionRow = { slug: string; decision: string; hgno: number | null; card_lexeme_id: string | null;
  definition: string | null; evidence: any };

export async function recordIdentityRecheck(supabase: Supa, lexemeId: string, kind: 'r9_decision' | 'bound_forms',
  slug: string, verdict: string, detail: unknown, jobId: string | null): Promise<void> {
  const { error } = await supabase.rpc('d10_record_naob_identity_recheck_v1', {
    p_lexeme_id: lexemeId, p_kind: kind, p_slug: slug, p_verdict: verdict, p_detail: detail ?? {}, p_job_id: jobId,
  });
  if (error) throw new Error(`IDENTITY_RECHECK_WRITE_FAILED:${error.message}`);
}

export async function closeIdentityRecheck(supabase: Supa, lexemeId: string, kind: 'r9_decision' | 'bound_forms',
  slug: string | null, detail: unknown): Promise<void> {
  const { error } = await supabase.rpc('d10_close_naob_identity_recheck_v1', {
    p_lexeme_id: lexemeId, p_kind: kind, p_slug: slug, p_detail: detail ?? {},
  });
  if (error) throw new Error(`IDENTITY_RECHECK_CLOSE_FAILED:${error.message}`);
}

// Every earlier decision (main_article / r9_card / r8_same_forms) is compared with the article now under its address:
//   article_updated                                   -> kept;
//   nothing of its own stored, page parsed, not contradicted -> kept as before (cannot be checked, not counted as checked);
//   otherwise the candidates of the NAOB search are compared: exactly one keeps the decision's identity -> a move.
// The moves are applied together in ONE call under the card's lock (d10_rebind_naob_homographs_v1), so two articles that
// swapped numbers are rebound at once and a concurrent division sees either all or none. A move whose target carries a
// decision that does not move, or two decisions with one target, or ambiguous / no candidates -> hold + problem
// (problems are kept on the main card: it is the item of the analysis). Card ids never change; history 'rebind'.
export async function reconcileNaobDecisions(supabase: Supa, lexeme: { id: string }, lemma: string,
  parsed: Array<{ slug: string; article: NaobArticle; identity?: NaobIdentity | null }>, jobId: string | null,
): Promise<{ hold: boolean; detail: Array<Record<string, unknown>>; decisions: Map<string, string> }> {
  const { data, error } = await supabase.rpc('d10_naob_homograph_decisions_v1', { p_main_lexeme_id: lexeme.id });
  if (error) throw new Error(`NAOB_DECISIONS_LOAD_FAILED:${error.message}`);
  const rows = (Array.isArray(data) ? data : []) as DecisionRow[];
  const decided = rows.filter((r) => ['main_article', 'r9_card', 'r8_same_forms'].includes(r.decision));
  const candidates = parsed.map((p) => ({ slug: p.slug, identity: p.identity ?? null }));
  const detail: Array<Record<string, unknown>> = [];
  const holds: Array<{ row: DecisionRow; verdict: string; why: Record<string, unknown> }> = [];
  const moves: Array<{ row: DecisionRow; to: string; before: unknown; comparisons: unknown }> = [];
  for (const row of decided) {
    const stored = storedIdentityOfDecision(lemma, row);
    const here = candidates.find((c) => c.slug === row.slug);
    const now = compareNaobIdentity(stored, here?.identity ?? null);
    // C-1207-04: only a positive identity keeps a decision; nothing of its own stored stays an open question (hold)
    if (now.verdict === 'article_updated') {
      await closeIdentityRecheck(supabase, lexeme.id, 'r9_decision', row.slug, { slug: row.slug, ...now });
      detail.push({ slug: row.slug, decision: row.decision, kept: true, ...now });
      continue;
    }
    const found = resolveNaobArticle(stored, candidates);
    if (found.status === 'unique' && found.slug !== row.slug) {
      moves.push({ row, to: found.slug, before: now, comparisons: found.comparisons });
    } else {
      holds.push({ row, verdict: now.verdict, why: { before: now, resolution: `candidates_${found.status}`,
        comparisons: found.comparisons } });
    }
  }
  // a target must be free after the moves: not two moves to one address, not an address whose decision stays
  const moving = new Set(moves.map((m) => m.row.slug));
  const staying = new Set(rows.filter((r) => !moving.has(r.slug)).map((r) => r.slug));
  const targetCount = new Map<string, number>();
  for (const m of moves) targetCount.set(m.to, (targetCount.get(m.to) ?? 0) + 1);
  const moved = new Map<string, string>();
  const valid = moves.filter((m) => {
    const ok = !staying.has(m.to) && targetCount.get(m.to) === 1;
    if (!ok) holds.push({ row: m.row, verdict: 'identity_undetermined', why: { before: m.before,
      resolution: 'candidate_address_taken', candidate: m.to, comparisons: m.comparisons } });
    return ok;
  });
  if (valid.length) {
    const { data: rebound, error: rebindError } = await supabase.rpc('d10_rebind_naob_homographs_v1', {
      p_main_lexeme_id: lexeme.id,
      p_moves: valid.map((m) => {
        const target = parsed.find((p) => p.slug === m.to)!;
        return { old_slug: m.row.slug, new_slug: m.to, hgno: slugNumber(m.to),
          definition: target.article.definitions.join(' | ') || null,
          evidence: { version: 'c1207-01', identity: target.identity ?? null, before: m.before, comparisons: m.comparisons } };
      }),
      p_job_id: jobId,
    });
    const status = rebindError ? 'error' : String((rebound as any)?.status ?? '');
    if (status === 'rebound' || status === 'already_rebound') {
      for (const m of valid) moved.set(m.row.slug, m.to);
      for (const m of valid) {
        await closeIdentityRecheck(supabase, lexeme.id, 'r9_decision', m.row.slug, { from: m.row.slug, to: m.to, status });
        detail.push({ slug: m.row.slug, decision: m.row.decision, rebound_to: m.to, status });
      }
    } else {
      for (const m of valid) holds.push({ row: m.row, verdict: 'identity_undetermined', why: { before: m.before,
        resolution: 'rebind_refused', candidate: m.to, rebind: rebindError?.message ?? rebound } });
    }
  }
  // the decisions by address after the moves
  const decisions = new Map<string, string>();
  for (const r of rows) if (!moved.has(r.slug)) decisions.set(r.slug, r.decision);
  for (const r of rows) if (moved.has(r.slug)) decisions.set(moved.get(r.slug)!, r.decision);
  // C-1207-01b: an article without a decision (also one listed below the main card) is not taken as new before it is
  // compared with every known article of this word (the decisions: main card, cards II..., R8): one that keeps a
  // known article's identity is a second candidate for it -> hold + problem, never a new card or a new main card.
  for (const c of candidates) {
    if (decisions.has(c.slug) || !c.identity) continue;
    for (const row of decided) {
      const same = compareNaobIdentity(storedIdentityOfDecision(lemma, row), c.identity);
      if (same.verdict !== 'article_updated') continue;
      holds.push({ row: { ...row, slug: c.slug }, verdict: 'identity_undetermined', why: {
        resolution: 'undecided_article_matches_known', known_decision_slug: row.slug, ...same } });
      break;
    }
  }
  for (const h of holds) {
    await recordIdentityRecheck(supabase, lexeme.id, 'r9_decision', h.row.slug, h.verdict,
      { decision: h.row.decision, card_lexeme_id: h.row.card_lexeme_id, ...h.why }, jobId);
    detail.push({ slug: h.row.slug, decision: h.row.decision, hold: h.why.resolution });
  }
  return { hold: holds.length > 0, detail, decisions };
}

// The plan by number ("lowest number = main card") must not move the main card to another article: an address whose
// decision is main_article stays main_article; a plan main_article on another address keeps that address's own
// decision, or is held for review when it has none. The number is only the technical order of the first division,
// never the choice of a meaning; an undecided article that keeps a known article's identity never reaches this point
// (reconcileNaobDecisions holds the division).
export function keepDecidedMain<T extends { slug: string; decision: string; reason?: string; review?: boolean }>(
  plan: T[], decisions: Map<string, string>): T[] {
  const mainSlug = [...decisions.entries()].find(([, d]) => d === 'main_article')?.[0] ?? null;
  if (!mainSlug) return plan;
  return plan.map((entry) => {
    if (entry.slug === mainSlug && entry.decision !== 'main_article') {
      return { ...entry, decision: 'main_article', reason: 'main_kept_by_article_identity', review: false } as T;
    }
    if (entry.slug !== mainSlug && entry.decision === 'main_article') {
      const own = decisions.get(entry.slug);
      return own && own !== 'main_article'
        ? { ...entry, decision: own, reason: 'decision_kept_by_article_identity', review: false } as T
        : { ...entry, decision: 'skipped', reason: 'article_listed_below_main_card', review: true } as T;
    }
    return entry;
  });
}

export async function processAll(
  supabase: Supa,
  lexemes: Array<{ id: string; lemma: string; pos: string }>,
  fetchImpl: FetchLike = sourceFetch,
  now: () => number = Date.now,
): Promise<LexemeResult[]> {
  const started = now();
  const results: LexemeResult[] = [];
  for (const lexeme of lexemes) {
    if (now() - started > TIME_BUDGET_MS) {
      results.push({ lexemeId: lexeme.id, lemma: lexeme.lemma, status: 'deferred' });
      continue;
    }
    try {
      results.push(await processLexeme(supabase, lexeme, fetchImpl));
    } catch (e) { throwIfSourceDeferred();
      if (isSourceDeferred(e)) throw e;
      results.push({ lexemeId: lexeme.id, lemma: lexeme.lemma, status: 'error',
        detail: e instanceof Error ? e.message : String(e) });
    }
  }
  return results;
}

// One orchestrator tick: up to SPLIT_LEXEMES_PER_CALL nouns of the job. A
// word is marked done for the job also after an error, so a broken page
// never blocks the job (it is retried by the next job / audit).
export async function processSplitJob(
  supabase: Supa,
  jobId: string,
  fetchImpl: FetchLike = sourceFetch,
  now: () => number = Date.now,
): Promise<{ ok: boolean; added: number; has_more: boolean; results: LexemeResult[] }> {
  const { data, error } = await supabase.rpc('d10_naob_split_candidates_for_job_v1', {
    p_job_id: jobId, p_limit: SPLIT_LEXEMES_PER_CALL + 1,
  });
  if (error) throw new Error(`SPLIT_CANDIDATES_FAILED:${error.message}`);
  const list = ((Array.isArray(data) ? data : []) as Array<{ lexeme_id: string; lemma: string; pos: string }>);
  const started = now();
  const results: LexemeResult[] = [];
  let added = 0;
  let processed = 0;
  for (const row of list.slice(0, SPLIT_LEXEMES_PER_CALL)) {
    if (processed > 0 && now() - started > SPLIT_TIME_BUDGET_MS) break;
    const lexeme = { id: row.lexeme_id, lemma: row.lemma, pos: row.pos };
    let result: LexemeResult & { added?: number };
    try {
      result = await processSplit(supabase, lexeme, jobId, fetchImpl);
    } catch (e) { throwIfSourceDeferred();
      if (isSourceDeferred(e)) throw e;
      result = { lexemeId: lexeme.id, lemma: lexeme.lemma, status: 'error',
        detail: e instanceof Error ? e.message : String(e) };
    }
    added += Number(result.added ?? 0);
    processed += 1;
    results.push(result);
    const { error: markError } = await supabase.rpc('d10_mark_naob_split_done_v1', {
      p_job_id: jobId, p_lexeme_id: lexeme.id,
      p_result: { status: result.status, added: result.added ?? 0 },
    });
    if (markError) throw new Error(`SPLIT_MARK_FAILED:${markError.message}`);
  }
  return { ok: results.every((r) => r.status !== 'error'), added, has_more: list.length > processed, results };
}

if (import.meta.main) {
  Deno.serve(sourceHandler(async (request: Request) => {
    if (request.method !== 'POST') return json({ ok: false, error: 'Use POST' }, 405);
    const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
    if (!hasInternalSecretApiKey(request.headers.get('apikey'), Deno.env.get('SUPABASE_SECRET_KEYS')) &&
        !hasInternalServiceAuthorization(request.headers.get('authorization'), serviceRoleKey)) {
      return json({ ok: false, error: 'INTERNAL_SERVICE_AUTH_REQUIRED' }, 403);
    }
    try {
      const body = await request.json().catch(() => ({}));
      const supabase = createClient(Deno.env.get('SUPABASE_URL')!, serviceRoleKey, {
        auth: { persistSession: false, autoRefreshToken: false },
      });
      if (body?.mode === 'split') {
        const jobId = typeof body?.jobId === 'string' ? body.jobId : '';
        if (!/^[0-9a-f-]{36}$/i.test(jobId)) return json({ ok: false, worker: WORKER_NAME, error: 'JOB_ID_REQUIRED' }, 400);
        const out = await processSplitJob(supabase, jobId);
        return json({ worker: WORKER_NAME, mode: 'split', ...out });
      }
      const ids = Array.isArray(body?.lexemeIds)
        ? [...new Set(body.lexemeIds.filter((id: unknown) => typeof id === 'string'))].slice(0, MAX_LEXEMES) as string[]
        : [];
      if (!ids.length) return json({ ok: true, worker: WORKER_NAME, processed: 0, results: [] });
      const { data: lexemes, error } = await supabase.from('lexemes').select('id, lemma, pos').in('id', ids);
      if (error) return json({ ok: false, worker: WORKER_NAME, error: error.message }, 500);
      const results = await processAll(supabase, (lexemes ?? []) as any[]);
      return json({ ok: results.every((r) => r.status !== 'error'), worker: WORKER_NAME,
        processed: results.length, results });
    } catch (e) { throwIfSourceDeferred();
      return json({ ok: false, worker: WORKER_NAME, error: e instanceof Error ? e.message : String(e) }, 500);
    }
  }));
}

function json(payload: unknown, status = 200): Response {
  return new Response(JSON.stringify(payload), {
    status, headers: { 'Content-Type': 'application/json; charset=utf-8' },
  });
}
