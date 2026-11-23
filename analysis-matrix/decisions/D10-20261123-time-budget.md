# D10-20261123 — time budget instead of longer waits; shared NAOB quota

**Decision (user, 23.11):** a step is bounded by TIME, not by count. Page sizes (8 / 6 / 3 / 20) stay as upper limits;
a step stops starting new source requests when its deadline is near, saves what it did, returns the rest to the same
job and stage; the next step continues. 45 s worker wait and 40 s step start stay.

**Why not a longer wait:** the supervisor lock is stale after 60 s (renewed only before a step) - a step waiting 90 s
lets a second tick take the same job; a tick over 120 s is cut by cron; Supabase gives 150 s for an HTTP answer. A
longer wait does not stop a running worker - a repeat while it still runs makes parallel duplicates.

**Why not an adaptive page size (8 -> 4 -> 12):** a time-bounded page adapts by itself to the speed of each source and
kind of work, without oscillation; a size regulator is needed only if the time budget is not enough (then shared per
chain, slow increase / fast decrease).

**Quota:** page size does not limit the request rate (two analyses at once). One shared limiter in the database counts
every HTTP request to NAOB (30 / 60 s, redirects included, 429 -> shared cooldown). No slot -> the check waits as
"continue later", not as an error.

**Normal continuation, not failure:** a budget or quota stop never counts as an attempt, never gives "not found",
never sends a card to the problem list.

**Where:** `_shared/source-request.ts`; migrations 20261123125425 / 130906 / 131929; pipeline-supervisor
(`checkpointSourceWait`), job-orchestrator, lexical-worker, job-enrichment-batch-worker; CHANGELOG C-1123-08; matrix
M119-M121; query 659.
