// C-1206-07 / C-1206-07b (decided 06-07.12.2026): ONE refusal entry for the batch path (runChunk) and the single-card
// path (processSingleCandidate) of ai-enrichment-worker, so both keep the same diagnostic: the reviewer's (or the
// deciding check's) reason, the sense diagnostic, the checks, the refused proposal and the generation requests really
// sent. Before C-1206-07b the single-card path recorded no generation request and threw only the code.
import { senseDiagnosticLine, QUALITY_VERSION } from './pos-sense-guard.ts';
import { generationRequestRecord, type GenerationRequestRecord } from './generation-request.ts';
import { EXPRESSION_GENERATION_MODEL } from './expression-ai.ts';
import { OPENAI_WORD_MODEL } from './openai-json.ts';

export type RefusalCandidate = {
  id: string;
  kind: string;
  qualityDiagnostic?: Record<string, unknown>;
  generationRequests?: GenerationRequestRecord[];
};

// C-1117-30: an expression has no refusal record of its own - the diagnostic goes into the reviewer's reason line
export function refusalEntry(candidate: RefusalCandidate, code: string,
  opts: { labelBlock?: string | null; approvedExample?: unknown } = {}): Record<string, unknown> {
  const qd: any = candidate.qualityDiagnostic ?? null;
  return { id: candidate.id, error: code,
    ...(opts.labelBlock ? { label_block: opts.labelBlock } : {}),
    ...(qd ? { review_reason: (candidate.kind === 'expression' && qd.sense_diagnostic
        ? senseDiagnosticLine(String(qd.reason ?? ''), qd.sense_diagnostic) : [qd.reason, qd.detail].filter(Boolean).join(': ')).slice(0, 500),
      ...(qd.sense_diagnostic ? { sense_diagnostic: qd.sense_diagnostic } : {}), review_checks: qd.checks ?? null,
      approved_example: opts.approvedExample ?? null,
      proposed: { uk: qd.approved_proposal?.answer?.translation_ua ?? null, en: qd.approved_proposal?.answer?.translation_en ?? null,
        example_nb: qd.approved_proposal?.answer?.example_nb ?? null } } : {}),
    // C-1206-07: what was really sent to the generator (kept in the journal evidence, not in the error text)
    generation_requests: candidate.generationRequests ?? [] };
}

// C-1206-07b: a final refusal of the single-card path - the message keeps its old form (code first, the same JSON
// suffixes), the full entry travels with it; the HTTP answer carries it as errors[] (top-level catch of index.ts).
export class AiRefusalError extends Error {
  readonly entry: Record<string, unknown>;
  constructor(message: string, entry: Record<string, unknown>) { super(message); this.name = 'AiRefusalError'; this.entry = entry; }
}

// C-1206-07b: a generation request of the single-card path, recorded as sent, before the call
export function recordGeneration(candidate: RefusalCandidate, attempt: number, request: unknown, openai: boolean,
  geminiModel: string = (globalThis as any).Deno?.env?.get?.('GEMINI_MODEL') ?? 'gemini-2.5-flash-lite'): void {
  candidate.generationRequests = [...(candidate.generationRequests ?? []), generationRequestRecord({ attempt,
    provider: openai ? 'openai' : 'gemini',
    model: openai ? (candidate.kind === 'expression' ? EXPRESSION_GENERATION_MODEL : OPENAI_WORD_MODEL) : geminiModel,
    policyVersion: QUALITY_VERSION, request })];
}
