export type ResidueWorkerResult={status:number;data:unknown};

export function isResidueRetryable(status:number,data:unknown):boolean {
  const text=JSON.stringify(data??'').toLowerCase();
  // C-1207-08: the final AI_REVIEW_TIMEOUT (two real review timeouts of the same proposal) is a technical failure that
  // is NOT retried again - its text names "timeouts", which the rules below would otherwise read as transient
  if(text.includes('ai_review_timeout:'))return false;
  // C-1207-19: the guarded publication refused to write (basis changed / a writer running / continuation held
  // elsewhere): nothing was written, the item is retried
  if(/ai_basis_changed|ai_basis_busy|ai_continuation_not_owner/.test(text))return true;
  // C-1217-10: the Lexin sentences of a card were refused - its next attempt makes an AI example instead
  if(text.includes('lexin_example_refused:'))return true;
  return status===0||status===429||(status>=500&&status<=599)||
    /"status"\s*:\s*5\d\d/.test(text)||text.includes('timeout')||
    text.includes('temporarily')||text.includes('unavailable')||
    text.includes('high demand')||text.includes('wallclocktime')||
    text.includes('worker_resource_limit')||text.includes('resource_exhausted')||
    text.includes('quota')||text.includes('missing_in_batch_response')||
    /"code"\s*:\s*429/.test(text)||
    // D10 15.10.2026: Ordbøkene server failure reported in an error text
    // ("Ordbokene returned HTTP 502") with a 4xx/200 wrapper status.
    ORDBOKENE_SERVER_ERROR.test(text)||
    // C-1123-41 (26.11.2026): a transport failure of a source request is transient (meddele 26.11 09:25:
    // "error sending request ... connection closed before message completed" was recorded permanent_batch_error)
    NETWORK_TRANSIENT.test(text);
}

const NETWORK_TRANSIENT=/error sending request|connection closed before message completed|connection reset|connection refused|broken pipe|tcp connect error|dns error|failed to lookup address|network is unreachable|econnreset|etimedout|socket hang up/i;

// D10 15.10.2026: Ordbøkene 5xx in a nested error text.
const ORDBOKENE_SERVER_ERROR=/ordbokene returned http 5\d\d/i;

// C-1207-10 (decided 08.12.2026): waiting for a continuation is not a failed attempt. An item whose every matched error
// is a wait goes to d10_record_enrichment_wait_v1 (retry without attempt_count):
//   budget - the model was not called, or its verdict is kept: counts towards the wait limit (8);
//   claimed - ownership is unavailable. Honor retry_after_s, but count the wait because a closed
//     continuation can also return claimed and can never release a live claim;
//   slot - both places for high reviews of the project were taken (C-1217-14): nothing was paid, the number of waits
//     depends on other cards and jobs - never counted;
//   timeout - a real review timeout: counted by the continuation itself (2 -> AI_REVIEW_TIMEOUT), not here.
// C-1215-03 (decided 15.12.2026): a wait is only for a call that did not pay for a model answer it then lost. A second
// attempt left for the next call (AI_RETRY_NEXT_CALL: its generation and review are paid and refused) and a timeout in the
// short window are ordinary attempts (at most three); with the wait limit one card paid up to nine times.
// A model error ('error'), a continuation the database could not keep, or any other error: the ordinary policy.
export type ContinuationWait = { kind: 'slot' | 'budget' | 'claimed' | 'timeout'; counts: boolean; retryAfter: number };
export const CONTINUATION_WAIT_LIMIT = 8;
export function continuationWaitOf(texts: readonly string[]): ContinuationWait | null {
  if (!texts.length) return null;
  const kinds: ContinuationWait[] = [];
  for (const t of texts) {
    if (/continuation not kept/i.test(t)) return null;
    const m = /AI_REVIEW_DEFERRED: (slot|budget|claimed|timeout)\b/.exec(t);
    if (m) {
      const after = Number(/retry_after_s=(\d+)/.exec(t)?.[1]);
      kinds.push(m[1] === 'claimed'
        ? { kind: 'claimed', counts: true, retryAfter: Number.isFinite(after) && after > 0 ? Math.min(after + 5, 600) : 60 }
        : { kind: m[1] as 'slot' | 'budget' | 'timeout', counts: m[1] === 'budget', retryAfter: 30 });
    } else return null;
  }
  const counting = kinds.find(k => k.counts);
  return counting ?? kinds.reduce((a, b) => (b.retryAfter > a.retryAfter ? b : a));
}

export function residueRetryDelaySeconds(result:ResidueWorkerResult):number {
  const data=result.data as Record<string,unknown>|null;
  const supplied=Number(data?.retry_after_seconds??data?.retry_after);
  if(Number.isFinite(supplied)&&supplied>0)return Math.min(Math.ceil(supplied),86400);
  const text=JSON.stringify(result.data??'');
  // D10 15.10.2026: an Ordbøkene outage lasts minutes, not seconds.
  if(ORDBOKENE_SERVER_ERROR.test(text))return 300;
  return result.status===429||/(?:\b429\b|resource_exhausted|quota)/i.test(text)
    ?120:30;
}
