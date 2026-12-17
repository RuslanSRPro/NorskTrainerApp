// C-1201-06/07 (decided 01.12.2026): when the AI content (ai_fallback translations and examples) of a card / expression
// is retired with a backup (SQL d10_retire_refused_ai_content_v2) instead of being kept:
//  - a confirmed refusal: words NO_OWN_MEANING_FOR_POS / ONLY_OTHER_POS_KNOWN, expressions NOT_A_FIXED_EXPRESSION;
//  - G7: the old content failed today's review AND the new generation failed too - both real review verdicts (D12 list),
//    never a failure (exception, missing review, identity problem). C-1216-13 (decided 16.12.2026): this one is NOT
//    retired any more - the worker keeps the old translation and marks it unconfirmed.
// MEANING_UNKNOWN alone retires nothing (the AI does not know; old content that passes today's review stays).
import { ENRICHMENT_REVIEW_CODES } from '../_shared/d10-review-decisions.ts';
import { normalizeWord } from '../_shared/d10-naob-forms.ts';
import { decodeHtmlEntities } from '../_shared/html-entities.ts';
import { naobOwnText } from '../_shared/naob-own-text.ts';

// C-1201-06: the refusal codes that say the word has no meaning of its own in this part of speech
export const OWN_MEANING_REFUSALS = new Set(['NO_OWN_MEANING_FOR_POS', 'ONLY_OTHER_POS_KNOWN']);
// C-1201-07: the refusal code that says an expression is a free combination, not a fixed unit
export const EXPRESSION_CONFIRMED_REFUSALS = new Set(['NOT_A_FIXED_EXPRESSION']);
export const G7_DOUBLE_REFUSAL = 'G7_OLD_AND_NEW_REFUSED';
// C-1207-11 (decided 08.12.2026, after «fare feil»): the meaning basis the old content was confirmed against is gone from
// today's context (here: an obsolete mark hid NAOB's explanation, the reviewer and the generator got an EMPTY basis and
// refused the translation NAOB itself confirms). A refusal without a basis is not a verdict about the old content.
export const AI_BASIS_LOST = 'AI_BASIS_LOST';
/** A context (JSON of the selected context) that carries a meaning basis: explanations or senses of a source. */
export function contextHasBasis(context: unknown): boolean {
  let c: any = context;
  if (typeof c === 'string') { try { c = JSON.parse(c); } catch { return false; } }
  // C-1216-11 (audit 86a635c5, styre kurs): «jf. kurs» was stored as an explanation and is none - an approval made with it had
  // no basis to lose, the card follows the ordinary rules instead of AI_BASIS_LOST
  const text = (x: any) => typeof x === 'string' ? x : typeof x?.definition === 'string' ? x.definition : null;
  const filled = (v: unknown) => Array.isArray(v) && v.some((x) => { const t = text(x); return t === null ? x != null && typeof x !== 'string' : !!naobOwnText(t); });
  return !!c && typeof c === 'object' && (filled(c.definitions) || filled(c.senses));
}
/** Old AI content (its enrichment evidence) that was approved with a meaning basis in its context. */
export function evidenceHadBasis(evidence: unknown): boolean {
  const e: any = evidence;
  return contextHasBasis(e?.review?.approved_proposal?.context) || contextHasBasis(e?.review?.source);
}
// C-1207-12 / C-1207-13 (decided 08.12.2026): the basis an old translation was approved with is the same basis today only
// when its IDENTITY is proven - «any own explanation today», a bare NAOB node or the same address prove nothing (the NAOB
// problem began with an article substituted under its old address; query 1065 B: 1865 NAOB nodes appear under slugs of
// other headwords). The selected sense of the old answer is compared, never only the article:
//  NAOB, identity path: the article identity recorded by the publication at the time of the approval (C-1207-01) and the
//    identity of today's CURRENT publication are the same article (compareNaobIdentity: article_updated), the node of
//    the selected expression is a native node (anchor_id_source naob) of today's current rows and belongs to both
//    identities; the selected sense under that node is unique (one record, or one with the same explanation). A new
//    wording is allowed here. A proven contradiction (another headword / part of speech) -> article_conflict.
//  NAOB, content path (the old identity was not recorded - approvals before 07.12 - or is undetermined): the same
//    native node, verified in today's current publication, the headword of today's article equal to the old address's
//    headword, and EXACTLY ONE today record of that node with the same explanation (labels in brackets kept: they carry
//    restrictions such as religious / dated / colloquial; only spacing and edge punctuation are normalized).
//  Ordbøkene, Lexin, Wiktionary: content only (the id of an Ordbøkene definition is not proven stable): the same article /
//    entry and the same explanation of the selected sense; one sense then and one now is NOT enough on its own.
// Several candidates -> not proven. Not proven -> AI_BASIS_LOST: the old translation is kept, not re-checked, not
// retired, not turned grey. A proven continuity only ADMITS the old translation to the review again; it confirms nothing
// about its quality. The evidence of the continuity (mode identity / content, what was compared) goes with the review.
// Expression contexts only (basis 'expression'); a word context keeps the C-1207-11 rule (a basis at all).
function contextObject(context: unknown): any {
  let c: any = context;
  if (typeof c === 'string') { try { c = JSON.parse(c); } catch { return null; } }
  return c && typeof c === 'object' ? c : null;
}
const normText = (v: unknown) => String(v ?? '').normalize('NFC').toLowerCase().replace(/\s+/g, ' ').trim();
/** An explanation for the comparison: spacing, case and edge punctuation normalized; bracketed labels KEPT. C-1215-04:
 *  HTML entities decoded (old contexts keep «&eacute;n», today's text is «én» since C-1118-08: the same letters). */
export function comparableExplanation(v: unknown): string {
  // C-1216-10: an approval made with «…; jf. X» and today's text without the reference have the same explanation
  const text = decodeHtmlEntities(String(v ?? ''));
  return normText(naobOwnText(text) || text).replace(/^[\s;,.:|]+|[\s;,.:|]+$/g, '').trim();
}
// C-1217-05 (D116, decided 17.12.2026): the dictionary changed the explanation of the SAME article / node. The old translation is
// then reviewed against today's explanation (it was: AI_BASIS_LOST in every analysis, never checked again - foreta seg «ta seg
// til» -> «ta seg til; gjøre»). Nothing is confirmed here: the review decides, today's expected sense is established before it
// (planKeptPairs), a refused old translation stays marked until a new one is accepted (D108). Only punctuation, case or the cut
// into lines differ -> the explanation is the same. Lost stays: another article, a missing node, a contradiction, two equal candidates.
const wordsOnly = (v: unknown) => comparableExplanation(v).replace(/[^\p{L}\p{N}[\]()≠=«»/%-]+/gu, ' ').trim();
const explanationParts = (v: unknown) => String(v ?? '').split(';').map(wordsOnly).filter(Boolean);
export function explanationChange(before: string, now: readonly string[]): 'same_words' | 'supplemented' | 'rewritten' {
  if (now.length === 1 && wordsOnly(before) === wordsOnly(now[0])) return 'same_words';
  const old = explanationParts(before);
  return old.length && now.length === 1 && old.every((p) => explanationParts(now[0]).includes(p)) ? 'supplemented' : 'rewritten';
}
/** The identity of one source record (an address of an explanation / sense / source): null = not identifiable. */
export function basisIdentityKey(address: unknown): string | null {
  const a: any = address;
  if (!a || typeof a !== 'object') return null;
  const provider = String(a.provider ?? a.source ?? '');
  if (provider === 'NAOB') {
    if (a.anchor_id != null && String(a.anchor_id).trim()) return `naob#${String(a.anchor_id).trim()}`;
    return a.slug != null && String(a.slug).trim() ? `naob-slug#${String(a.slug).trim()}` : null;
  }
  if (provider === 'Ordbokene') {
    const id = String(a.article_id ?? '').trim();
    return /^\d+$/.test(id) ? `ordbokene:${String(a.dictionary ?? 'bm').toLowerCase()}#${id}` : null;
  }
  if (provider === 'Lexin' || provider === 'Wiktionary') {
    const p = provider.toLowerCase();
    if (a.kind === 'idiom') return a.parent_entry_id != null && normText(a.idiom_text)
      ? `${p}-idiom#${String(a.parent_entry_id)}|${normText(a.idiom_text)}` : null;
    return a.entry_id != null && String(a.entry_id).trim() ? `${p}#${String(a.entry_id).trim()}` : null;
  }
  return null;
}
// C-1207-14: sense = the identity of the ADDRESSED sense (two senses of one article are two candidates even with the same
// text; the sources of one single explanation are one sense - technical repeats of one record)
type BasisRecord = { provider: string; address: any; text: string; key: string | null; hint: boolean; sense: string };
function senseIdentity(key: string | null, address: any, fallback: string): string {
  // a NAOB page is its own candidate (the same node under two addresses is not proven to be one record)
  if (String(address?.provider ?? '') === 'NAOB') return `${key}|${String(address?.slug ?? '')}`;
  if (fallback === 'single') return `${key}|single`;   // the sources of the ONE explanation of the context: one sense
  const own = address?.position ?? address?.candidate_id ?? address?.sense_id ?? address?.sense_no ?? null;
  return `${key}|${own != null ? String(own) : fallback}`;
}
/** The explanation records of a context: senses (address + explanation), a single explanation with its sources, hints. */
export function basisRecords(context: unknown, withHints = true): BasisRecord[] {
  const c = contextObject(context);
  if (!c) return [];
  const out: BasisRecord[] = [];
  const add = (address: any, text: unknown, hint: boolean, fallback: string) => {
    const t = typeof text === 'string' ? text.trim() : '';
    if (!address || typeof address !== 'object' || !t) return;
    const key = basisIdentityKey(address);
    out.push({ provider: String(address.provider ?? address.source ?? ''), address, text: t, key, hint, sense: senseIdentity(key, address, fallback) });
  };
  const senses = Array.isArray(c.senses) ? c.senses : [];
  if (senses.length) senses.forEach((s: any, i: number) => add(s?.address, s?.definition, false, `ref:${s?.ref ?? i}`));
  else {
    const defs = (Array.isArray(c.definitions) ? c.definitions : []).filter((d: unknown) => typeof d === 'string' && d.trim());
    if (defs.length === 1) for (const src of Array.isArray(c.sources) ? c.sources : []) add(src, defs[0], false, 'single');
  }
  if (withHints) (Array.isArray(c.hint_definitions) ? c.hint_definitions : []).forEach((h: any, i: number) =>
    add(h?.address, h?.definition, true, `hint:${i}`));
  return out;
}
function oldSenseRefs(evidence: any): string[] {
  const answer = evidence?.review?.approved_proposal?.answer ?? {};
  const refs = Array.isArray(answer.sense_refs) ? answer.sense_refs : evidence?.sense_ref ? [evidence.sense_ref] : [];
  return refs.filter((r: unknown): r is string => typeof r === 'string' && r.trim().length > 0);
}
function oldContextOf(evidence: any): any {
  return contextHasBasis(evidence?.review?.approved_proposal?.context) ? evidence.review.approved_proposal.context :
    contextHasBasis(evidence?.review?.source) ? evidence.review.source : null;
}
/** The record of the sense THIS old row renders (null = not determinable): its own sense_ref, the sense named at its rank
 *  in the old answer (C-1207-14: every kept pair, not only the first), the only named sense, or the one explanation. */
export function selectedOldRecord(evidence: unknown, rank?: number | null): BasisRecord | null {
  const e: any = evidence;
  const c = contextObject(oldContextOf(e));
  if (!c) return null;
  const senses = Array.isArray(c.senses) ? c.senses : [];
  if (senses.length) {
    const refs = oldSenseRefs(e);
    const own = typeof e?.sense_ref === 'string' && e.sense_ref.trim() ? e.sense_ref.trim() : undefined;
    const r = Number(rank);
    const main = own ?? (Number.isInteger(r) && r >= 1 && refs[r - 1] !== undefined ? refs[r - 1] : refs.length === 1 ? refs[0] : undefined);
    const s = main !== undefined ? senses.find((x: any) => x?.ref === main) : undefined;
    return s ? basisRecords({ senses: [s] }, false)[0] ?? null : null;
  }
  const recs = basisRecords(c, false);
  const keys = new Set(recs.map((r) => r.key));
  return recs.length && keys.size === 1 && !keys.has(null) ? recs[0] : null;
}
/** C-1207-21: the sha of the NAOB snapshot of `slug` the review saw (evidence.basis_snapshots), or null. */
export function reviewedSnapshotSha(evidence: unknown, slug: string): string | null {
  const list = (evidence as any)?.basis_snapshots;
  if (!Array.isArray(list)) return null;
  const hit = list.find((x: any) => x?.provider === 'NAOB' && x?.slug === slug && typeof x?.source_html_sha256 === 'string' && x.source_html_sha256);
  return hit ? hit.source_html_sha256 : null;
}
/** When the old translation was approved (the time its NAOB article identity is looked up for). */
export function approvedAt(evidence: unknown, rowUpdatedAt?: string | null): string | null {
  const t = (evidence as any)?.review?.reviewed_at;
  return typeof t === 'string' && t ? t : rowUpdatedAt ?? null;
}
export type NaobBasisFacts = Record<string, { identity?: any; sha?: string; fetched_at?: string; native_anchors?: string[];
  identity_source?: 'recorded' | 'cache_snapshot' } | undefined>;
export const oldFactKey = (slug: string, at: string | null) => `old|${slug}|${at ?? ''}`;
export const currentFactKey = (slug: string) => `cur|${slug}`;
type OldRow = { evidence?: unknown; updated_at?: string | null; translation_rank?: number | null };
/** The NAOB identities the comparison needs (d10_naob_basis_identity_v1 items): old addresses at approval, today's addresses. */
export function basisFactRequests(rows: readonly OldRow[], todayContext: unknown): Array<{ k: string; slug: string; at?: string; sha?: string }> {
  const out = new Map<string, { k: string; slug: string; at?: string; sha?: string }>();
  for (const r of rows) {
    const sel = selectedOldRecord(r?.evidence, r?.translation_rank ?? null);
    if (sel?.provider !== 'NAOB' || !sel.address?.slug) continue;
    const at = approvedAt(r?.evidence, r?.updated_at ?? null);
    // C-1207-21: the snapshot the review saw (recorded by the guarded publication) is asked for exactly
    const sha = reviewedSnapshotSha(r?.evidence, sel.address.slug);
    if (at) out.set(oldFactKey(sel.address.slug, at), { k: oldFactKey(sel.address.slug, at), slug: sel.address.slug, at,
      ...(sha ? { sha } : {}) });
  }
  for (const rec of basisRecords(todayContext)) {
    if (rec.provider === 'NAOB' && rec.address?.slug) out.set(currentFactKey(rec.address.slug), { k: currentFactKey(rec.address.slug), slug: rec.address.slug });
  }
  return [...out.values()];
}
export type BasisLossReason = 'no_basis_today' | 'selected_sense_unaddressed' | 'naob_node_missing' | 'other_source' |
  'node_not_verified_today' | 'article_conflict' | 'article_headword_differs' | 'explanation_differs' | 'ambiguous_candidates';
export type BasisContinuity = { lost: boolean; mode: 'identity' | 'content' | 'changed' | null; reason: BasisLossReason | null;
  evidence: Record<string, unknown> };
// C-1207-16 (query 1071 B: «(for)», «(for)_3» -> headword «for»): the headword of an ADDRESS - its homograph number
// removed and, only when the whole address base is wrapped in one pair of parentheses (NAOB's notation of a headword
// written in parentheses), that pair. Nothing else is removed, and expressions / explanations are never touched by this.
export function addressHeadword(slug: string): string {
  const base = String(slug).replace(/_\d+$/, '');
  const wrapped = /^\(([^()]+)\)$/.exec(base);
  return normalizeWord(wrapped ? wrapped[1] : base);
}
const slugHeadword = addressHeadword;
// C-1217-01 (control runs 16.12: spørre ut, spørre seg for, spørre seg selv, spør om): before 10.12 the paragraphs of ONE Ordbøkene
// definition were kept as a plain list without senses, so the old answer could not name its sense and the card was never checked
// again. Which paragraph it rendered does not matter when ALL of them, in their order, are exactly today's one explanation of the
// same article (the rule of C-1215-04). One old source, not NAOB (its nodes are proven by identity). C-1217-05: the one explanation
// of the same article only got more -> changed; a paragraph that is gone leaves the rendered one unknown -> lost.
function unaddressedParagraphs(oldContext: unknown, todayContext: unknown): Record<string, unknown> | null {
  const c = contextObject(oldContext);
  const sources = Array.isArray(c?.sources) ? c.sources : [];
  const parts = (Array.isArray(c?.definitions) ? c.definitions : []).filter((d: unknown) => typeof d === 'string' && d.trim()).map((d: string) => d.trim());
  if ((Array.isArray(c?.senses) && c.senses.length) || sources.length !== 1 || parts.length < 2) return null;
  const key = basisIdentityKey(sources[0]), provider = String(sources[0]?.provider ?? '');
  if (!key || provider === 'NAOB') return null;
  const today = basisRecords(todayContext).filter((r) => r.key === key);
  if (today.length !== 1) return null;
  const change = explanationChange(parts.join('; '), [today[0].text]);
  if (change === 'rewritten' || (change === 'supplemented' && today[0].hint)) return null;
  return { provider, old: { provider, article_id: sources[0].article_id ?? null, key, explanation: parts.join('; ') },
    today: { article_id: today[0].address?.article_id ?? null, hint: today[0].hint, explanation: today[0].text },
    ...(change === 'supplemented' ? { change } : { checks: ['all_old_explanations_joined'] }) };
}
/** Whether the basis one old row was approved with is today's basis, proven by identity or by content (see above). */
export function basisContinuity(evidence: unknown, todayContext: unknown, facts: NaobBasisFacts = {},
  rowUpdatedAt: string | null = null, rank: number | null = null): BasisContinuity {
  const e: any = evidence;
  const keep = (mode: 'identity' | 'content' | null, ev: Record<string, unknown> = {}): BasisContinuity => ({ lost: false, mode, reason: null, evidence: ev });
  const lose = (reason: BasisLossReason, ev: Record<string, unknown> = {}): BasisContinuity => ({ lost: true, mode: null, reason, evidence: ev });
  const oldContext = oldContextOf(e);
  if (!oldContext) return keep(null);   // never had a basis: ordinary rules
  if (!contextHasBasis(todayContext)) return lose('no_basis_today');
  if (contextObject(oldContext)?.basis !== 'expression' || contextObject(todayContext)?.basis !== 'expression') return keep(null);
  const sel = selectedOldRecord(e, rank);
  if (!sel) {
    const joined = unaddressedParagraphs(oldContext, todayContext);   // C-1217-01, C-1217-05
    return joined?.change ? { lost: false, mode: 'changed', reason: 'explanation_differs', evidence: joined }
      : joined ? keep('content', joined) : lose('selected_sense_unaddressed', { rank });
  }
  const old = { provider: sel.provider, slug: sel.address?.slug ?? null, anchor_id: sel.address?.anchor_id ?? null,
    article_id: sel.address?.article_id ?? null, key: sel.key, explanation: sel.text };
  const today = basisRecords(todayContext);
  const same = (r: BasisRecord) => comparableExplanation(r.text) === comparableExplanation(sel.text);
  // C-1217-05: the records are of the proven article / node, none has the old explanation
  const changed = (rs: BasisRecord[], ev: Record<string, unknown>): BasisContinuity => {
    const own = rs.filter((r) => !r.hint);
    if (!own.length) return lose('explanation_differs', ev);   // the old source is only a hint today: another basis
    const change = explanationChange(sel.text, own.map((r) => r.text));
    return change === 'same_words' ? keep('content', { provider: sel.provider, ...ev, checks: ['same_words'] })
      : { lost: false, mode: 'changed', reason: 'explanation_differs', evidence: { provider: sel.provider, ...ev, change } };
  };
  const show = (r: BasisRecord) => ({ slug: r.address?.slug ?? null, anchor_id: r.address?.anchor_id ?? null,
    article_id: r.address?.article_id ?? null, hint: r.hint, explanation: r.text });
  if (sel.provider === 'NAOB') {
    const anchor = sel.address?.anchor_id != null ? String(sel.address.anchor_id) : '';
    if (!anchor) return lose('naob_node_missing', { old });
    const candidates = today.filter((r) => r.provider === 'NAOB' && String(r.address?.anchor_id ?? '') === anchor);
    if (!candidates.length) return lose('other_source', { old });
    const verified = candidates.filter((r) => {
      const cur = facts[currentFactKey(String(r.address?.slug ?? ''))];
      return !!cur?.identity && (cur.native_anchors ?? []).map(String).includes(anchor) &&
        (cur.identity.anchors ?? []).map(String).includes(anchor);
    });
    if (!verified.length) return lose('node_not_verified_today', { old, today: candidates.map(show) });
    const at = approvedAt(e, rowUpdatedAt);
    const oldFact = old.slug && at ? facts[oldFactKey(old.slug, at)] : undefined;
    const curOf = (r: BasisRecord) => facts[currentFactKey(String(r.address?.slug ?? ''))]!;
    // C-1207-14: the identity path only with COMPLETE identities (headword and part of speech on both sides) that agree
    // explicitly: the same headword, a shared part of speech, the node in both records of anchors. A general «one shared
    // anchor» verdict is not enough. Incomplete -> the content path; a proven contradiction -> article_conflict.
    const complete = (id: any) => !!normalizeWord(id?.headword) && Array.isArray(id?.pos_bases) && id.pos_bases.length > 0;
    const posShared = (a: any, b: any) => a.pos_bases.some((p: string) => b.pos_bases.includes(p));
    const contradicts = (a: any, b: any) => (!!normalizeWord(a?.headword) && !!normalizeWord(b?.headword) &&
      normalizeWord(a.headword) !== normalizeWord(b.headword)) ||
      (Array.isArray(a?.pos_bases) && a.pos_bases.length > 0 && Array.isArray(b?.pos_bases) && b.pos_bases.length > 0 && !posShared(a, b));
    let pool = verified;
    // C-1216-01 (decided 16.12.2026; live pairs pels / pelsen #53332953, kurs_2 / kursen #57175742, igjennom /
    // igjennom|gjennom_2 #52931607): one NAOB node published under two addresses is ONE candidate. All of it is needed: the
    // same native node in both current publications (every record of `verified` has it), the same explanation, and
    // complete, compatible article identities (headword and part of speech). The text alone never joins records; both
    // addresses stay in the evidence. Records of one address are never joined here (two senses of one node).
    const oneNode = (rs: BasisRecord[]): boolean => rs.length > 1 &&
      new Set(rs.map((r) => String(r.address?.slug ?? ''))).size === rs.length &&
      rs.every((r) => String(r.address?.anchor_id ?? '') === anchor && comparableExplanation(r.text) === comparableExplanation(rs[0].text) &&
        complete(curOf(r).identity) && normalizeWord(curOf(r).identity.headword) === normalizeWord(curOf(rs[0]).identity.headword) &&
        rs.every((x) => posShared(curOf(r).identity, curOf(x).identity)));
    const addresses = (rs: BasisRecord[]) => (rs.length > 1 ? { same_node_addresses: rs.map((r) => ({ ...show(r), identity_sha: curOf(r).sha })) } : {});
    // C-1207-21: an identity "at the approval" that does not contain the approved node is not the snapshot the review saw
    // (a re-fetch of the same snapshot moved its time forward and an older snapshot was taken - som et tent lys, lys_3):
    // it is no evidence at all - neither for article_conflict nor for the headword check of the content path
    const recordedOldId = oldFact?.identity ?? null;
    const oldIdWithoutNode = !!recordedOldId && !(recordedOldId.anchors ?? []).map(String).includes(anchor);
    const oldId = oldIdWithoutNode ? null : recordedOldId;
    if (oldId) {
      const compatible = verified.filter((r) => !contradicts(oldId, curOf(r).identity));
      if (!compatible.length) return lose('article_conflict', { old, old_identity_sha: oldFact!.sha,
        today: verified.map((r) => ({ ...show(r), headword: curOf(r).identity?.headword ?? null, pos_bases: curOf(r).identity?.pos_bases ?? null })) });
      const proven = compatible.filter((r) => {
        const cur = curOf(r).identity;
        return complete(oldId) && complete(cur) && normalizeWord(oldId.headword) === normalizeWord(cur.headword) &&
          posShared(oldId, cur) && (oldId.anchors ?? []).map(String).includes(anchor);
      });
      if (proven.length) {
        const pick = proven.length === 1 ? proven : proven.filter(same);
        const senses = new Set(pick.map((r) => r.sense));
        const joined = oneNode([...new Map(pick.map((r) => [r.sense, r])).values()]);
        if (pick.length && (senses.size === 1 || joined)) return keep('identity', { ...(joined ? addresses([...new Map(pick.map((r) => [r.sense, r])).values()]) : {}), provider: 'NAOB', old, old_identity_sha: oldFact!.sha,
          today: { ...show(pick[0]), identity_sha: curOf(pick[0]).sha, identity_source: curOf(pick[0]).identity_source ?? 'recorded' },
          checks: ['headword', 'part_of_speech', 'node_in_both_identities', 'native_node'] });
        return lose('ambiguous_candidates', { old, today: proven.map(show) });
      }
      pool = compatible;   // incomplete / not positively the same article: the content path below
    }
    // content path: today's identity must be complete enough to show the headword of the old address (and of the old
    // identity when it has one)
    pool = pool.filter((r) => {
      const head = normalizeWord(curOf(r).identity?.headword);
      return !!head && head === slugHeadword(String(old.slug ?? '')) && (!normalizeWord(oldId?.headword) || head === normalizeWord(oldId.headword));
    });
    if (!pool.length) return lose('article_headword_differs', { old, today: verified.map((r) => ({ ...show(r), headword: curOf(r).identity?.headword ?? null })) });
    const matched = pool.filter(same);
    const matches = [...new Map(matched.map((r) => [r.sense, r])).values()];   // technical repeats of one record once
    if (matches.length === 1 || oneNode(matches)) return keep('content', { provider: 'NAOB', old, ...addresses(matches),
      old_identity: oldIdWithoutNode ? 'not_the_approved_snapshot' : oldFact?.identity ? 'undetermined' : 'not_recorded',
      today: { ...show(matches[0]), identity_sha: curOf(matches[0]).sha, identity_source: curOf(matches[0]).identity_source ?? 'recorded' } });
    return matches.length > 1 ? lose('ambiguous_candidates', { old, today: matches.map(show) })
      : changed(pool, { old, today: pool.map(show) });
  }
  // Ordbøkene, Lexin, Wiktionary: the same article / entry and the same explanation of the selected sense
  if (!sel.key) return lose('selected_sense_unaddressed', { old });
  const candidates = today.filter((r) => r.key === sel.key);
  if (!candidates.length) return lose('other_source', { old });
  // C-1207-14: two addressed senses with the same explanation are two candidates (ambiguous), not one text
  const matched = [...new Map(candidates.filter(same).map((r) => [r.sense, r])).values()];
  if (matched.length === 1) return keep('content', { provider: sel.provider, old, today: show(matched[0]) });
  if (matched.length > 1) return lose('ambiguous_candidates', { old, today: matched.map(show) });
  // C-1215-04: the same paragraphs, stored in another shape. Until 10.12 every explanation of ONE Ordbøkene definition was
  // its own sense («fra forstanden» + «tullete, forstyrret»), now they are one sense joined by «; ». Proven only when ALL
  // the old explanations of this article, in their order, are exactly today's one explanation - nothing added or removed.
  if (candidates.length === 1) {
    const parts = basisRecords(oldContext, false).filter((r) => r.key === sel.key).map((r) => r.text.trim());
    if (parts.length > 1 && comparableExplanation(parts.join('; ')) === comparableExplanation(candidates[0].text)) {
      return keep('content', { provider: sel.provider, old, today: show(candidates[0]), checks: ['all_old_explanations_joined'] });
    }
  }
  return changed(candidates, { old, today: candidates.map(show) });
}
/** C-1215-04: the problem in one short line (the report shows it as it is); the full comparison goes in its own field. */
export function basisLossText(reason: BasisLossReason | null, evidence: any): string {
  const q = (v: unknown) => { const t = String(v ?? '').trim(); return `«${t.length > 90 ? t.slice(0, 89) + '…' : t}»`; };
  const before = evidence?.old?.explanation ? ` ${evidence.old.provider}: ${q(evidence.old.explanation)}` : '';
  const now = Array.isArray(evidence?.today) && evidence.today.length ? ` -> ${evidence.today.slice(0, 2).map((t: any) => q(t?.explanation)).join(', ')}` : '';
  return `${AI_BASIS_LOST}: ${reason}:${before}${now}${before || now ? '; ' : ' '}the old translation is kept, not re-checked`;
}
/** The continuity of the old rows: the first row whose basis is lost, otherwise the first proven one (or null). */
export function basisContinuityOf(candidate: { selectedContext?: string | null; g7Old?: unknown; basisFacts?: NaobBasisFacts },
  oldRows?: unknown, facts?: NaobBasisFacts): BasisContinuity | null {
  const rows: OldRow[] = Array.isArray(oldRows) ? oldRows : ((candidate.g7Old as any)?.rows ?? []);
  const f = facts ?? candidate.basisFacts ?? {};
  let proven: BasisContinuity | null = null;
  for (const r of rows) {
    const c = basisContinuity(r?.evidence, candidate.selectedContext, f, r?.updated_at ?? null, r?.translation_rank ?? null);
    if (c.lost) return c;
    if (!proven && c.mode) proven = c;
  }
  return proven;
}
export type BasisLoss = BasisContinuity;
/** C-1217-07 for a WORD: the senses of its article are named by numbers the dictionary may move. Refused only on proof: the
 *  explanation the old translation was approved with stands under ANOTHER number today and not under the offered one. A mere
 *  rewording is left to the review (the explanations of words were rendered differently before: no proof of another sense). */
export function wordSenseMoved(todayContext: unknown, oldEvidence: unknown): string | null {
  const ref = oldSenseRefs(oldEvidence)[0];
  const list = (c: unknown): any[] => { const s = contextObject(c)?.senses; return Array.isArray(s) ? s : []; };
  const before = list(oldContextOf(oldEvidence)).find((s) => s?.sense_id === ref), senses = list(todayContext);
  const key = comparableExplanation(before?.definition);
  if (!ref || !key || !senses.length) return null;
  const now = senses.filter((s) => comparableExplanation(s?.definition) === key);
  return now.length && !now.some((s) => s.sense_id === ref)
    ? `OLD_SENSE_MOVED: the old translation was made for «${String(before.definition).slice(0, 120)}», today that is sense ${now[0].sense_id}, not ${ref}` : null;
}
// C-1217-07 (user's remark on D116, 17.12.2026): an old translation is never bound silently to another sense of its article.
// A translation approved while the article had ONE explanation carries no address; with several senses today the plan offers it as
// the expected main sense (R8) and only the reviewer stood between it and a replaced meaning (henger: a trailer beside a hanger).
// Its own explanation decides: found in the sense it is offered for -> reviewed as before; found in another one, or gone -> no
// review of this translation, a new one is made for today's main sense. Returns the reason in words, null = bound.
export function senseNotProven(todayContext: unknown, oldEvidence: unknown, continuity: BasisContinuity, offeredRef: string | null | undefined): string | null {
  const senses = (contextObject(todayContext)?.senses ?? []) as any[];
  if (!Array.isArray(senses) || senses.length < 2) return null;
  const own = oldSenseRefs(oldEvidence)[0];
  if (own && senses.some((s) => s?.ref === own || (Array.isArray(s?.legacy_refs) && s.legacy_refs.includes(own)))) return null;
  const before = String((continuity.evidence?.old as any)?.explanation ?? ''), now = (continuity.evidence?.today as any)?.explanation;
  // identity path: NAOB may have reworded the proven node - today's wording of that node is the sense
  const wanted = continuity.mode !== 'changed' && typeof now === 'string' ? now : before;
  if (!wanted) return null;   // no explanation to compare (the card had none): the ordinary rules
  const same = senses.filter((s) => comparableExplanation(s?.definition) === comparableExplanation(wanted));
  const found = same.length ? same : senses.filter((s) => explanationChange(wanted, [String(s?.definition ?? '')]) !== 'rewritten');
  if (found.length === 1 && found[0].ref === offeredRef) return null;
  const q = `«${wanted.length > 120 ? wanted.slice(0, 119) + '…' : wanted}»`;
  return found.length === 1 ? `OLD_SENSE_IS_ANOTHER: the old translation was made for ${q}, today that is not the main sense of the article`
    : `OLD_SENSE_GONE: the old translation was made for ${q}; the article has several senses today and none is proven to be this one`;
}
/** The first old row whose basis is not proven today (null = none). */
export function basisLossOf(candidate: { selectedContext?: string | null; g7Old?: unknown; basisFacts?: NaobBasisFacts },
  oldRows?: unknown, facts?: NaobBasisFacts): BasisContinuity | null {
  const c = basisContinuityOf(candidate, oldRows, facts);
  return c?.lost ? c : null;
}
/** The old content was approved with a basis whose continuity today is not proven. */
export function basisLostOf(candidate: { selectedContext?: string | null; g7Old?: unknown; basisFacts?: NaobBasisFacts },
  oldRows?: unknown, facts?: NaobBasisFacts): boolean {
  return basisLossOf(candidate, oldRows, facts) !== null;
}

// C-1201-07: a decision about the card (D12 list), never a failure: an exception text, a missing review or an identity
// problem does not retire anything
// C-1206-07: a protocol error of the review answer (no / two verdicts, another lemma) is not a verdict about the content:
// it never retires old content (before C-1206-07 it was AI_POS_SENSE_REVIEW_REJECTED and could count as a refusal)
const REVIEW_VERDICT_CODES: ReadonlySet<string> = new Set(ENRICHMENT_REVIEW_CODES.filter((c) => c !== 'AI_REVIEW_PROTOCOL_ERROR'));
export function retireReasonOf(candidate: { kind: string; diagnoseOnly?: boolean; qualityDiagnostic?: unknown; g7Old?: unknown;
  selectedContext?: string | null; basisFacts?: NaobBasisFacts },
  finalVerdict: string | null | undefined): string | null {
  if (candidate.diagnoseOnly) return null;
  // C-1207-11: old content confirmed with a basis is never retired while today's context has none
  if (candidate.g7Old && basisLostOf(candidate)) return null;
  const code = String((candidate.qualityDiagnostic as any)?.sense_diagnostic?.refusal?.code ?? '');
  if (candidate.kind === 'lexeme' && OWN_MEANING_REFUSALS.has(code)) return code;
  if (candidate.kind === 'expression' && EXPRESSION_CONFIRMED_REFUSALS.has(code)) return code;
  const oldCode = String((candidate.g7Old as any)?.code ?? '');
  // C-1216-03 (R-EN, decided 16.12.2026): an English of another sense never removes an earlier Ukrainian (stevne «прямувати»)
  const mismatch = 'AI_EXISTING_LANGUAGE_SENSE_MISMATCH', rows = (candidate.g7Old as any)?.rows;
  if ((oldCode === mismatch || finalVerdict === mismatch) && Array.isArray(rows) && rows.length &&
      rows.every((r: any) => r?.language_code === 'uk')) return null;
  // C-1216-07 (audit 288a07b6, sette pels): the old translation was right and only retold the explanation, the new attempts
  // failed - the card kept nothing. A right old translation is replaced by an accepted one, never by an empty card.
  if ((candidate.g7Old as any)?.retoldOnly === true) return null;
  return candidate.g7Old && REVIEW_VERDICT_CODES.has(oldCode) && REVIEW_VERDICT_CODES.has(String(finalVerdict ?? ''))
    ? G7_DOUBLE_REFUSAL : null;
}
