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
/** The old content had a basis and today's context has none: the basis was lost, nothing is decided about the content. */
export function basisLostOf(candidate: { selectedContext?: string | null; g7Old?: unknown }, oldRows?: unknown): boolean {
  const rows = Array.isArray(oldRows) ? oldRows : ((candidate.g7Old as any)?.rows ?? []);
  return rows.some((r: any) => evidenceHadBasis(r?.evidence)) && !contextHasBasis(candidate.selectedContext);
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
