import assert from "node:assert/strict";
import { test } from "node:test";

import { ownsJob, supervisorStillRunning } from "../../_shared/job-status-policy.ts";

test("job status is readable only by its authenticated owner", () => {
  const owner = "11111111-1111-4111-8111-111111111111";
  const foreignUser = "22222222-2222-4222-8222-222222222222";

  assert.equal(ownsJob(owner, owner), true);
  assert.equal(ownsJob(owner, foreignUser), false);
  assert.equal(ownsJob(null, owner), false);
  assert.equal(ownsJob(undefined, owner), false);
  assert.equal(ownsJob(owner, ""), false);
});

test("C-1123-10: a new job without a supervisor row is still running, an old one or a recorded finish is not", () => {
  const now = Date.parse("2026-11-23T17:01:00Z");
  const fresh = { createdAt: "2026-11-23T17:00:45Z", nowMs: now };
  // the item trigger wrote 'done' 15 s after the start; the supervisor has not picked the job up yet
  assert.equal(supervisorStillRunning("done", "completed", null, fresh), true);
  assert.equal(supervisorStillRunning("ready", "completed", "", fresh), true);
  // the supervisor recorded the end
  assert.equal(supervisorStillRunning("done", "completed", null, { ...fresh, executionCompleted: true }), false);
  // explicit final status
  assert.equal(supervisorStillRunning("completed", "completed", null, fresh), false);
  // legacy job without a supervisor, older than 30 min
  assert.equal(supervisorStillRunning("done", "completed", null, { createdAt: "2026-11-20T10:00:00Z", nowMs: now }), false);
  // supervisor row present: as before
  assert.equal(supervisorStillRunning("done", "completed", "enrichment", fresh), true);
  assert.equal(supervisorStillRunning("done", "completed", "done", fresh), false);
  // not completed by items: never held here
  assert.equal(supervisorStillRunning("processing", "running", null, fresh), false);
});
