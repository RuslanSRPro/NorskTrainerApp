import { aggregateAssessmentPages } from "./aggregate.ts";
import type {
  AggregateAssessment,
  AssessmentPage,
  EntityEvidenceSnapshot,
  ExecutionState,
  QualityStage,
} from "./contract.ts";
import { evaluateCompletion } from "./evaluator.ts";
import { isGateReviewItem } from "../../d10-review-decisions.ts";

export interface SnapshotRpcResult {
  snapshot_version: string;
  snapshot_token: string;
  captured_at: string;
  execution_state: ExecutionState;
  counts: {
    total_items: number;
    total_entities: number;
    unresolved_items: number;
    excluded_items?: number;
  };
  unresolved_items: unknown[];
  excluded_items?: unknown[];
  page: {
    cursor: string | null;
    next_cursor: string | null;
    has_more: boolean;
    entities: EntityEvidenceSnapshot[];
  };
}

export interface SnapshotPageRequest {
  job_id: string;
  cursor: string | null;
  limit: number;
  expected_snapshot_token: string | null;
}

export type FetchSnapshotPage = (
  request: SnapshotPageRequest,
) => Promise<SnapshotRpcResult>;

export interface CompletionEvaluation {
  execution_state: ExecutionState;
  quality_state: QualityStage;
  learner_ready: boolean;
  source_counts: SnapshotRpcResult["counts"];
  unresolved_items: unknown[];
  unresolved_items_block_completion: boolean;
  report: AggregateAssessment;
  // D10 15.10.2026: words marked "for review" (AI translation rejected twice)
  // that do not block the job; the words themselves stay not ready.
  review_marked_entities?: string[];
  // D10 25.10.2026 (point 4): words stopped at the admission gate with a
  // review reason (_shared/d10-review-decisions.ts). They are listed for
  // review and do not block the job; any other unresolved item still does.
  review_items?: unknown[];
  // D10 25.10.2026 (variant A): NAOB-form cards accepted with a mark
  naob_accepted_entities?: string[];
}

// D10 15.10.2026 (agreed "a + b"): a lexeme whose AI translation was rejected
// by the review model twice carries identity.ai_review_rejected. If its ONLY
// blockers are missing translations, it does not stop the job.
export function reviewMarkedEntityKeys(
  assessments: AggregateAssessment["assessments"],
  markedKeys: ReadonlySet<string>,
): string[] {
  return assessments.filter((assessment) =>
    assessment.quality_stage !== "ready" &&
    markedKeys.has(assessment.entity_key) &&
    assessment.blockers.length > 0 &&
    assessment.blockers.every((issue) => issue.code === "TRANSLATION_MISSING")
  ).map((assessment) => assessment.entity_key).sort();
}

// D10 25.10.2026 (agreed, variant A): a card without an Ordbøkene article
// but with NAOB forms (identity.naob_forms) is "ready with a mark", like an
// AI translation with "≈". It does not block the job when its ONLY gaps are
// these (no Ordbøkene identity / Ordbøkene forms, AI-only translation).
const NAOB_ACCEPTED_CODES = new Set([
  "IDENTITY_NOT_VERIFIED",
  "REQUIRED_FORMS_MISSING",
  "PARADIGM_UNKNOWN",
  "AI_ONLY_TRANSLATION",
]);

export function naobAcceptedEntityKeys(
  assessments: AggregateAssessment["assessments"],
  naobKeys: ReadonlySet<string>,
): string[] {
  return assessments.filter((assessment) =>
    assessment.quality_stage !== "ready" &&
    naobKeys.has(assessment.entity_key) &&
    assessment.blockers.length > 0 &&
    assessment.blockers.every((issue) => NAOB_ACCEPTED_CODES.has(issue.code))
  ).map((assessment) => assessment.entity_key).sort();
}

export interface EvaluateJobOptions {
  page_limit?: number;
  max_pages?: number;
}

function integerInRange(
  value: number | undefined,
  fallback: number,
  min: number,
  max: number,
): number {
  if (value === undefined) return fallback;
  if (!Number.isInteger(value) || value < min || value > max) {
    throw new Error(`INTEGER_RANGE:${min}:${max}`);
  }
  return value;
}

export function deriveQualityState(
  report: AggregateAssessment,
  unresolvedItems: readonly unknown[],
): QualityStage {
  if (unresolvedItems.length > 0 || report.quality_counts.needs_review > 0) {
    return "needs_review";
  }
  if (report.quality_counts.blocked > 0) return "blocked";
  if (report.quality_counts.provisional > 0) return "provisional";
  if (report.quality_counts.ready === report.total_entities) return "ready";
  return "blocked";
}

export async function evaluateJobCompletion(
  fetchPage: FetchSnapshotPage,
  jobId: string,
  options: EvaluateJobOptions = {},
): Promise<CompletionEvaluation> {
  // D10 13.11.2026 (agreed): default page 50 (the SQL maximum) instead of 20.
  // Each snapshot page recomputes the job fingerprint and in production costs
  // >= 1 s (506: min 1 046 ms, mean 3 194 ms) while a bigger page costs about
  // the same (505: 20 -> 146 ms, 50 -> 169 ms warm): gå 8 pages -> 3.
  const pageLimit = integerInRange(options.page_limit, 50, 1, 50);
  const maxPages = integerInRange(options.max_pages, 100, 1, 1000);
  const pages: AssessmentPage[] = [];
  let cursor: string | null = null;
  let expectedSnapshotToken: string | null = null;
  let executionState: ExecutionState | null = null;
  let sourceCounts: SnapshotRpcResult["counts"] | null = null;
  let unresolvedItems: unknown[] = [];
  const reviewMarkedKeys = new Set<string>();
  const naobKeys = new Set<string>();

  for (let pageNumber = 1; pageNumber <= maxPages; pageNumber += 1) {
    const snapshot = await fetchPage({
      job_id: jobId,
      cursor,
      limit: pageLimit,
      expected_snapshot_token: expectedSnapshotToken,
    });

    if (!snapshot?.page || !Array.isArray(snapshot.page.entities)) {
      throw new Error("INVALID_SNAPSHOT_RESPONSE");
    }
    if (
      expectedSnapshotToken !== null &&
      snapshot.snapshot_token !== expectedSnapshotToken
    ) {
      throw new Error("SNAPSHOT_CHANGED");
    }
    if (executionState && snapshot.execution_state !== executionState) {
      throw new Error("EXECUTION_STATE_CHANGED");
    }

    expectedSnapshotToken = snapshot.snapshot_token;
    executionState ??= snapshot.execution_state;
    sourceCounts ??= snapshot.counts;
    unresolvedItems = snapshot.unresolved_items ?? [];

    pages.push({
      snapshot_token: snapshot.snapshot_token,
      cursor: snapshot.page.cursor,
      next_cursor: snapshot.page.next_cursor,
      has_more: snapshot.page.has_more,
      assessments: snapshot.page.entities.map(evaluateCompletion),
    });
    for (const entity of snapshot.page.entities) {
      if ((entity.identity as unknown as { ai_review_rejected?: unknown })?.ai_review_rejected === true) {
        reviewMarkedKeys.add(entity.entity_key);
      }
      if ((entity.identity as unknown as { naob_forms?: unknown })?.naob_forms === true) {
        naobKeys.add(entity.entity_key);
      }
    }

    if (!snapshot.page.has_more) break;
    if (!snapshot.page.next_cursor || snapshot.page.next_cursor === cursor) {
      throw new Error("INVALID_PAGE_CURSOR");
    }
    cursor = snapshot.page.next_cursor;
  }

  if (pages.at(-1)?.has_more) throw new Error("MAX_PAGES_EXCEEDED");
  if (!executionState || !sourceCounts) {
    throw new Error("INVALID_SNAPSHOT_RESPONSE");
  }

  const report = aggregateAssessmentPages(pages);
  const reviewMarkedOnly = reviewMarkedEntityKeys(report.assessments, reviewMarkedKeys);
  const naobAccepted = naobAcceptedEntityKeys(report.assessments, naobKeys);
  // both kinds do not block the job; the words themselves keep their marks
  const reviewMarked = [...new Set([...reviewMarkedOnly, ...naobAccepted])].sort();
  const reviewItems = unresolvedItems.filter((item) => isGateReviewItem(item as never));
  const blockingUnresolved = unresolvedItems.filter((item) => !isGateReviewItem(item as never));
  const unresolvedItemsBlockCompletion = blockingUnresolved.length > 0;
  // Every not-ready entity is a review-marked word -> the job counts as ready.
  const onlyReviewMarked = reviewMarked.length > 0 &&
    report.learner_ready_entities + reviewMarked.length === report.total_entities;
  const qualityState = onlyReviewMarked && !unresolvedItemsBlockCompletion
    ? "ready" as QualityStage
    : deriveQualityState(report, blockingUnresolved);
  const learnerReady = executionState === "completed" &&
    !unresolvedItemsBlockCompletion && qualityState === "ready" &&
    report.learner_ready_entities + (onlyReviewMarked ? reviewMarked.length : 0) ===
      report.total_entities;

  return {
    execution_state: executionState,
    quality_state: qualityState,
    learner_ready: learnerReady,
    source_counts: sourceCounts,
    unresolved_items: unresolvedItems,
    unresolved_items_block_completion: unresolvedItemsBlockCompletion,
    report,
    review_marked_entities: reviewMarkedOnly,
    naob_accepted_entities: naobAccepted,
    review_items: reviewItems,
  };
}
