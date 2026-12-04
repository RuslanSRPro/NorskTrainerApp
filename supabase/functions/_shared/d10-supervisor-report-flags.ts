// C-1204-05: the family flags of the job report, one rule for both fields. The family of stage 2 counts as skipped
// when its own step failed 3 times OR the stage-2 orchestrator could not finish (exhausted). A reader of the old
// field family_injection_skipped must not miss the second case. Pure, shared by pipeline-supervisor and its tests.
export function familyReportFlags(input: { stage2: boolean; familySkipped: boolean; stage2Exhausted: boolean }) {
  const skipped = input.familySkipped || input.stage2Exhausted;
  return {
    family_injection_skipped: skipped,
    stage2_family_injection_skipped: input.stage2 && skipped,
  };
}
