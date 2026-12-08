// C-1201-06/07 (decided 01.12.2026): when the AI content (ai_fallback translations and examples) of a card / expression
// is retired with a backup (SQL d10_retire_refused_ai_content_v2) instead of being kept:
//  - a confirmed refusal: words NO_OWN_MEANING_FOR_POS / ONLY_OTHER_POS_KNOWN, expressions NOT_A_FIXED_EXPRESSION;
//  - G7: the old content failed today's review AND the new generation failed too - both real review verdicts (D12 list),
//    never a failure (exception, missing review, identity problem).
// MEANING_UNKNOWN alone retires nothing (the AI does not know; old content that passes today's review stays).
import { ENRICHMENT_REVIEW_CODES } from '../_shared/d10-review-decisions.ts';
import { compareNaobIdentity } from '../_shared/naob-article-identity.ts';   // C-1207-13
import { normalizeWord } from '../_shared/d10-naob-forms.ts';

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
  const filled = (v: unknown) => Array.isArray(v) && v.some((x) => (typeof x === 'string' ? x.trim() : x != null));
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
/** An explanation for the comparison: spacing, case and edge punctuation normalized; bracketed labels KEPT. */
export function comparableExplanation(v: unknown): string {
  return normText(v).replace(/^[\s;,.:|]+|[\s;,.:|]+$/g, '').trim();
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
type BasisRecord = { provider: string; address: any; text: string; key: string | null; hint: boolean };
/** The explanation records of a context: senses (address + explanation), a single explanation with its sources, hints. */
export function basisRecords(context: unknown, withHints = true): BasisRecord[] {
  const c = contextObject(context);
  if (!c) return [];
  const out: BasisRecord[] = [];
  const add = (address: any, text: unknown, hint: boolean) => {
    const t = typeof text === 'string' ? text.trim() : '';
    if (!address || typeof address !== 'object' || !t) return;
    out.push({ provider: String(address.provider ?? address.source ?? ''), address, text: t, key: basisIdentityKey(address), hint });
  };
  const senses = Array.isArray(c.senses) ? c.senses : [];
  if (senses.length) for (const s of senses) add(s?.address, s?.definition, false);
  else {
    const defs = (Array.isArray(c.definitions) ? c.definitions : []).filter((d: unknown) => typeof d === 'string' && d.trim());
    if (defs.length === 1) for (const src of Array.isArray(c.sources) ? c.sources : []) add(src, defs[0], false);
  }
  if (withHints) for (const h of Array.isArray(c.hint_definitions) ? c.hint_definitions : []) add(h?.address, h?.definition, true);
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
/** The record of the old SELECTED sense (null = not determinable): the named sense, or the one explanation of the basis. */
export function selectedOldRecord(evidence: unknown): BasisRecord | null {
  const e: any = evidence;
  const c = contextObject(oldContextOf(e));
  if (!c) return null;
  const senses = Array.isArray(c.senses) ? c.senses : [];
  if (senses.length) {
    const main = oldSenseRefs(e)[0];
    const s = main !== undefined ? senses.find((x: any) => x?.ref === main) : undefined;
    return s ? basisRecords({ senses: [s] }, false)[0] ?? null : null;
  }
  const recs = basisRecords(c, false);
  const keys = new Set(recs.map((r) => r.key));
  return recs.length && keys.size === 1 && !keys.has(null) ? recs[0] : null;
}
/** When the old translation was approved (the time its NAOB article identity is looked up for). */
export function approvedAt(evidence: unknown, rowUpdatedAt?: string | null): string | null {
  const t = (evidence as any)?.review?.reviewed_at;
  return typeof t === 'string' && t ? t : rowUpdatedAt ?? null;
}
export type NaobBasisFacts = Record<string, { identity?: any; sha?: string; fetched_at?: string; native_anchors?: string[] } | undefined>;
export const oldFactKey = (slug: string, at: string | null) => `old|${slug}|${at ?? ''}`;
export const currentFactKey = (slug: string) => `cur|${slug}`;
type OldRow = { evidence?: unknown; updated_at?: string | null };
/** The NAOB identities the comparison needs (d10_naob_basis_identity_v1 items): old addresses at approval, today's addresses. */
export function basisFactRequests(rows: readonly OldRow[], todayContext: unknown): Array<{ k: string; slug: string; at?: string }> {
  const out = new Map<string, { k: string; slug: string; at?: string }>();
  for (const r of rows) {
    const sel = selectedOldRecord(r?.evidence);
    if (sel?.provider !== 'NAOB' || !sel.address?.slug) continue;
    const at = approvedAt(r?.evidence, r?.updated_at ?? null);
    if (at) out.set(oldFactKey(sel.address.slug, at), { k: oldFactKey(sel.address.slug, at), slug: sel.address.slug, at });
  }
  for (const rec of basisRecords(todayContext)) {
    if (rec.provider === 'NAOB' && rec.address?.slug) out.set(currentFactKey(rec.address.slug), { k: currentFactKey(rec.address.slug), slug: rec.address.slug });
  }
  return [...out.values()];
}
export type BasisLossReason = 'no_basis_today' | 'selected_sense_unaddressed' | 'naob_node_missing' | 'other_source' |
  'node_not_verified_today' | 'article_conflict' | 'article_headword_differs' | 'explanation_differs' | 'ambiguous_candidates';
export type BasisContinuity = { lost: boolean; mode: 'identity' | 'content' | null; reason: BasisLossReason | null;
  evidence: Record<string, unknown> };
const slugHeadword = (slug: string) => normalizeWord(String(slug).replace(/_\d+$/, ''));
/** Whether the basis one old row was approved with is today's basis, proven by identity or by content (see above). */
export function basisContinuity(evidence: unknown, todayContext: unknown, facts: NaobBasisFacts = {},
  rowUpdatedAt: string | null = null): BasisContinuity {
  const e: any = evidence;
  const keep = (mode: 'identity' | 'content' | null, ev: Record<string, unknown> = {}): BasisContinuity => ({ lost: false, mode, reason: null, evidence: ev });
  const lose = (reason: BasisLossReason, ev: Record<string, unknown> = {}): BasisContinuity => ({ lost: true, mode: null, reason, evidence: ev });
  const oldContext = oldContextOf(e);
  if (!oldContext) return keep(null);   // never had a basis: ordinary rules
  if (!contextHasBasis(todayContext)) return lose('no_basis_today');
  if (contextObject(oldContext)?.basis !== 'expression' || contextObject(todayContext)?.basis !== 'expression') return keep(null);
  const sel = selectedOldRecord(e);
  if (!sel) return lose('selected_sense_unaddressed');
  const old = { provider: sel.provider, slug: sel.address?.slug ?? null, anchor_id: sel.address?.anchor_id ?? null,
    article_id: sel.address?.article_id ?? null, key: sel.key, explanation: sel.text };
  const today = basisRecords(todayContext);
  const same = (r: BasisRecord) => comparableExplanation(r.text) === comparableExplanation(sel.text);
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
    let pool = verified;
    if (oldFact?.identity) {
      const compared = verified.map((r) => ({ r, cmp: compareNaobIdentity(oldFact.identity, curOf(r).identity) }));
      const compatible = compared.filter((x) => x.cmp.verdict !== 'identity_incompatible');
      if (!compatible.length) return lose('article_conflict', { old, old_identity_sha: oldFact.sha,
        today: compared.map((x) => ({ ...show(x.r), verdict: x.cmp.verdict, reasons: x.cmp.reasons })) });
      const proven = compatible.filter((x) => x.cmp.verdict === 'article_updated' &&
        (oldFact.identity.anchors ?? []).map(String).includes(anchor));
      if (proven.length) {
        const pick = proven.length === 1 ? proven : proven.filter((x) => same(x.r));
        if (pick.length === 1) return keep('identity', { provider: 'NAOB', old, old_identity_sha: oldFact.sha,
          today: { ...show(pick[0].r), identity_sha: curOf(pick[0].r).sha }, verdict: pick[0].cmp.verdict, reasons: pick[0].cmp.reasons });
        return lose('ambiguous_candidates', { old, today: proven.map((x) => show(x.r)) });
      }
      pool = compatible.map((x) => x.r);   // undetermined: the content path below
    } else {
      pool = verified.filter((r) => normalizeWord(curOf(r).identity?.headword) === slugHeadword(String(old.slug ?? '')));
      if (!pool.length) return lose('article_headword_differs', { old, today: verified.map((r) => ({ ...show(r), headword: curOf(r).identity?.headword })) });
    }
    const matches = pool.filter(same);
    if (matches.length === 1) return keep('content', { provider: 'NAOB', old, old_identity: oldFact?.identity ? 'undetermined' : 'not_recorded',
      today: { ...show(matches[0]), identity_sha: curOf(matches[0]).sha } });
    return matches.length > 1 ? lose('ambiguous_candidates', { old, today: matches.map(show) })
      : lose('explanation_differs', { old, today: pool.map(show) });
  }
  // Ordbøkene, Lexin, Wiktionary: the same article / entry and the same explanation of the selected sense
  if (!sel.key) return lose('selected_sense_unaddressed', { old });
  const candidates = today.filter((r) => r.key === sel.key);
  if (!candidates.length) return lose('other_source', { old });
  const texts = new Set(candidates.filter(same).map((r) => comparableExplanation(r.text)));
  if (texts.size === 1) return keep('content', { provider: sel.provider, old, today: show(candidates.find(same)!) });
  return lose('explanation_differs', { old, today: candidates.map(show) });
}
/** The continuity of the old rows: the first row whose basis is lost, otherwise the first proven one (or null). */
export function basisContinuityOf(candidate: { selectedContext?: string | null; g7Old?: unknown; basisFacts?: NaobBasisFacts },
  oldRows?: unknown, facts?: NaobBasisFacts): BasisContinuity | null {
  const rows: OldRow[] = Array.isArray(oldRows) ? oldRows : ((candidate.g7Old as any)?.rows ?? []);
  const f = facts ?? candidate.basisFacts ?? {};
  let proven: BasisContinuity | null = null;
  for (const r of rows) {
    const c = basisContinuity(r?.evidence, candidate.selectedContext, f, r?.updated_at ?? null);
    if (c.lost) return c;
    if (!proven && c.mode) proven = c;
  }
  return proven;
}
export type BasisLoss = BasisContinuity;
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
  return candidate.g7Old && REVIEW_VERDICT_CODES.has(oldCode) && REVIEW_VERDICT_CODES.has(String(finalVerdict ?? ''))
    ? G7_DOUBLE_REFUSAL : null;
}
