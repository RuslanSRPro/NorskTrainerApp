// C-1206-07 (decided 06.12.2026): a refusal keeps the basis that was REALLY sent to the generator, recorded when the
// request is built - never reconstructed after the refusal (hakke i stykker 26.11: the record had only a diagnostic,
// basis_kind none, so whether the context was empty could not be established). Recorded: the request item as sent
// (context, requested fields, previous rejection, limits), the provider and model, the attempt and the rule versions.
// Never keys or headers (the request item holds none). A request longer than the limit is kept as its beginning with
// an explicit truncated flag and both sizes - a cut is never silent.
export const GENERATION_REQUEST_MAX_CHARS = 12000;

export type GenerationRequestRecord = {
  version: 'd10_generation_request_v1';
  recorded_at: string;
  attempt: number;
  provider: string;
  model: string;
  policy_version: string | null;
  request: unknown | null;
  request_text?: string;
  truncated: boolean;
  request_chars: number;
  kept_chars: number;
};

export function generationRequestRecord(args: { attempt: number; provider: string; model: string;
  policyVersion?: string | null; request: unknown }, maxChars = GENERATION_REQUEST_MAX_CHARS): GenerationRequestRecord {
  const text = JSON.stringify(args.request ?? null) ?? 'null';
  const truncated = text.length > maxChars;
  return {
    version: 'd10_generation_request_v1',
    recorded_at: new Date().toISOString(),
    attempt: args.attempt,
    provider: args.provider,
    model: args.model,
    policy_version: args.policyVersion ?? null,
    request: truncated ? null : args.request ?? null,
    ...(truncated ? { request_text: text.slice(0, maxChars) } : {}),
    truncated,
    request_chars: text.length,
    kept_chars: truncated ? maxChars : text.length,
  };
}
