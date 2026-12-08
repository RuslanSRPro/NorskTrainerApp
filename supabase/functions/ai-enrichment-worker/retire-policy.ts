// C-1201-06/07 (decided 01.12.2026): when the AI content (ai_fallback translations and examples) of a card / expression
// is retired with a backup (SQL d10_retire_refused_ai_content_v2) instead of being kept:
//  - a confirmed refusal: words NO_OWN_MEANING_FOR_POS / ONLY_OTHER_POS_KNOWN, expressions NOT_A_FIXED_EXPRESSION;
//  - G7: the old content failed today's review AND the new generation failed too - both real review verdicts (D12 list),
//    never a failure (exception, missing review, identity problem).
// MEANING_UNKNOWN alone retires nothing (the AI does not know; old content that passes today's review stays).
import { ENRICHMENT_REVIEW_CODES } from '../_shared/d10-review-decisions.ts';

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
// C-1207-12 (decided 08.12.2026): «any own explanation today» does not prove that it is the basis the old translation was
// confirmed against (the NAOB problem began with exactly such a substitution of an article). The IDENTITY of the basis of
// the old selected sense is compared, never its address, homograph number or text:
//  - NAOB: the NAOB node (anchor_id) - a renumbered article (fare_1 -> fare_2) keeps its node, the slug may change
//    (a confirmed transfer of the binding); without an anchor only the same slug proves it;
//  - Ordbøkene: dictionary + article_id (stable across homograph numbering);
//  - Lexin / Wiktionary: the entry (idiom: parent entry + idiom text), never the gloss;
//  - a new wording of the same explanation is not a loss (no text is compared).
// The old source present in today's context (as the basis or as a hint of another dictionary) = continuity established:
// the review judges the old translation against today's basis. Another article / source, or a basis whose identity is
// not recorded = continuity not established -> AI_BASIS_LOST with the old data kept.
// Expression contexts only (basis 'expression'); a word context keeps the C-1207-11 rule (a basis at all).
function contextObject(context: unknown): any {
  let c: any = context;
  if (typeof c === 'string') { try { c = JSON.parse(c); } catch { return null; } }
  return c && typeof c === 'object' ? c : null;
}
const normText = (v: unknown) => String(v ?? '').normalize('NFC').toLowerCase().replace(/\s+/g, ' ').trim();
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
type BasisIdentity = { expression: boolean; basis: Set<string>; anywhere: Set<string>; senses: Map<string, string | null> };
/** The identities of a context: of its basis (senses, sources), of anything in it (basis + hints), per sense ref. */
export function basisIdentity(context: unknown): BasisIdentity {
  const c = contextObject(context);
  const out: BasisIdentity = { expression: c?.basis === 'expression', basis: new Set(), anywhere: new Set(), senses: new Map() };
  if (!c) return out;
  const add = (set: Set<string>, address: unknown) => { const k = basisIdentityKey(address); if (k) set.add(k); return k; };
  for (const s of Array.isArray(c.senses) ? c.senses : []) {
    const k = add(out.basis, s?.address);
    if (typeof s?.ref === 'string') out.senses.set(s.ref, k);
  }
  for (const src of Array.isArray(c.sources) ? c.sources : []) add(out.basis, src);
  for (const k of out.basis) out.anywhere.add(k);
  for (const h of Array.isArray(c.hint_definitions) ? c.hint_definitions : []) add(out.anywhere, h?.address);
  return out;
}
function oldSenseRefs(evidence: any): string[] {
  const answer = evidence?.review?.approved_proposal?.answer ?? {};
  const refs = Array.isArray(answer.sense_refs) ? answer.sense_refs : evidence?.sense_ref ? [evidence.sense_ref] : [];
  return refs.filter((r: unknown): r is string => typeof r === 'string' && r.trim().length > 0);
}
export type BasisLoss = { lost: boolean; reason: 'no_basis_today' | 'basis_unaddressed' | 'other_source' | null;
  old: string[]; today: string[] };
/** Whether the basis one old row was confirmed against is today's basis (by identity), see C-1207-12 above. */
export function basisContinuity(evidence: unknown, todayContext: unknown): BasisLoss {
  const e: any = evidence;
  const oldContext = contextHasBasis(e?.review?.approved_proposal?.context) ? e.review.approved_proposal.context :
    contextHasBasis(e?.review?.source) ? e.review.source : null;
  const today = basisIdentity(todayContext);
  const none: BasisLoss = { lost: false, reason: null, old: [], today: [...today.basis] };
  if (!oldContext) return none;   // never had a basis: ordinary rules
  if (!contextHasBasis(todayContext)) return { ...none, lost: true, reason: 'no_basis_today' };
  const old = basisIdentity(oldContext);
  if (!old.expression || !today.expression) return none;   // word contexts: C-1207-11 rule only
  // the old SELECTED sense (the first sense of the old answer) when the old context names it; otherwise the old basis
  const main = oldSenseRefs(e)[0];
  const selected = main !== undefined && old.senses.has(main) ? [old.senses.get(main)].filter((k): k is string => !!k) :
    main !== undefined && old.senses.size ? [] : [...old.basis];
  if (!selected.length) return { ...none, lost: true, reason: 'basis_unaddressed' };
  if (!selected.some((k) => today.anywhere.has(k))) return { ...none, lost: true, reason: 'other_source', old: selected };
  return { ...none, old: selected };
}
/** The first old row whose basis is lost today (null = none): see basisContinuity. */
export function basisLossOf(candidate: { selectedContext?: string | null; g7Old?: unknown }, oldRows?: unknown): BasisLoss | null {
  const rows = Array.isArray(oldRows) ? oldRows : ((candidate.g7Old as any)?.rows ?? []);
  for (const r of rows) {
    const loss = basisContinuity((r as any)?.evidence, candidate.selectedContext);
    if (loss.lost) return loss;
  }
  return null;
}
/** The old content was confirmed against a basis that today's context does not carry (none, or another source). */
export function basisLostOf(candidate: { selectedContext?: string | null; g7Old?: unknown }, oldRows?: unknown): boolean {
  return basisLossOf(candidate, oldRows) !== null;
}

// C-1201-07: a decision about the card (D12 list), never a failure: an exception text, a missing review or an identity
// problem does not retire anything
// C-1206-07: a protocol error of the review answer (no / two verdicts, another lemma) is not a verdict about the content:
// it never retires old content (before C-1206-07 it was AI_POS_SENSE_REVIEW_REJECTED and could count as a refusal)
const REVIEW_VERDICT_CODES: ReadonlySet<string> = new Set(ENRICHMENT_REVIEW_CODES.filter((c) => c !== 'AI_REVIEW_PROTOCOL_ERROR'));
export function retireReasonOf(candidate: { kind: string; diagnoseOnly?: boolean; qualityDiagnostic?: unknown; g7Old?: unknown;
  selectedContext?: string | null },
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
