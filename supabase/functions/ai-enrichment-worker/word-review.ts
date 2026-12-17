// supabase/functions/ai-enrichment-worker/word-review.ts
// C-1218-08 (D129, decided by the user 17.12.2026 after C-1218-06 / C-1218-07): the reviewer of WORDS is gpt-6-luna; the generator
// and the instruction are unchanged. The only place that names the reviewer. One card per call, as it was measured: several cards
// in one answer take longer (two cards: up to 9.7 s) and the caller has 40 s. The calls run side by side; a failed one defers its
// own card only, the verdicts of the others stay.
import { reviewGenerated, type ReviewInput } from './pos-sense-guard.ts';
import { failureDeferral } from './call-deadline.ts';
import { throwIfSourceDeferred } from '../_shared/source-request.ts';

export const WORD_REVIEWER = 'openai' as const;
export const WORD_REVIEW_PARALLEL = 8;   // the batch worker sends at most 8 cards
type Note = (ref: number, evidence: Record<string, unknown>) => void;

export async function reviewWords(inputs: ReviewInput[], onAccepted?: Note, onRejected?: Note,
  onVerdict?: (ref: number, decision: string | null, evidence: Record<string, unknown>) => void): Promise<Map<number, string | null>> {
  const decisions = new Map<number, string | null>(), failures: unknown[] = [];
  let next = 0;
  const lane = async () => {
    while (next < inputs.length) {
      const input = inputs[next++];
      let evidence: Record<string, unknown> | undefined;
      try {
        const one = await reviewGenerated([input], (ref, e) => { evidence = e; onAccepted?.(ref, e); },
          (ref, e) => { evidence = e; onRejected?.(ref, e); }, WORD_REVIEWER);
        for (const [ref, d] of one) { decisions.set(ref, d); if (evidence) onVerdict?.(ref, d, evidence); }
      } catch (e) { throwIfSourceDeferred();
        failures.push(e);
        decisions.set(input.ref, failureDeferral(e, `word review failed: ${String((e as any)?.message ?? e).slice(0, 200)}`));
      }
    }
  };
  await Promise.all(Array.from({ length: Math.min(WORD_REVIEW_PARALLEL, inputs.length) }, lane));
  if (inputs.length && failures.length === inputs.length) throw failures[0];   // no verdict at all: a failed review, as before
  return decisions;
}
