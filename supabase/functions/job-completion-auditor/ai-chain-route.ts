// C-1207-16 (decided 09.12.2026): the completion audit never generates AI content outside the journal of the AI chains.
// Job 4bde3706: «som et tent lys» was refused in its chain (no_data, AI_SENSE_REF_UNKNOWN); the audit «healed» it with a
// direct ai-enrichment-worker call, and a translation the journal never saw was written (8 generation + 4 review calls
// after the chains had closed). Now, per incomplete item of the audit page, from the journal of THIS job:
//   decision  - the AI chain ended done / no_data: that is the decision about the item; it is listed with its reason, and
//               an item missing only translation / example counts as complete (decided, as the review marks of words);
//   technical - the chain ended failed (attempts used, not a decision about the content): listed, never healed;
//   required  - no final outcome (never run, retry, processing): routed back to the chains by pipeline-supervisor (one
//               reroute per job, through the same journal: job_id, attempts, refusal memory), never healed directly.
export type AiChainState = { item_id: string; chain: string; status: string; outcome_code?: string | null;
  error_code?: string | null };
export const AI_CHAIN_OF = { expression: 'expression_ai_fallback', lexeme: 'authoritative_ai_fallback' } as const;
const FINAL = new Set(['done', 'no_data', 'failed']);
const CONTENT = new Set(['translation_ua', 'translation_en', 'example']);
export type AiRoute = { route: 'decision' | 'technical' | 'required'; complete: boolean; reason: string };

export function aiChainRoute(kind: 'expression' | 'lexeme', missing: readonly string[], states: readonly AiChainState[]): AiRoute {
  const own = states.filter((s) => s.chain === AI_CHAIN_OF[kind]);
  const final = own.find((s) => FINAL.has(String(s.status)));
  if (!final) return { route: 'required', complete: false,
    reason: own.length ? `AI_CHAIN_PENDING: ${own.map((s) => s.status).join(', ')}` : 'AI_CHAIN_NOT_RUN' };
  const reason = ['AI_CHAIN_DECISION:', final.status, final.outcome_code, final.error_code].filter(Boolean).join(' ');
  if (final.status === 'failed') return { route: 'technical', complete: false, reason };
  return { route: 'decision', complete: missing.length > 0 && missing.every((f) => CONTENT.has(f)), reason };
}
