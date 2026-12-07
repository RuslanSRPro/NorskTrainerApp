# C-1206-07 test 1 — route of an expression item with a card but without expression_id (behaviour test)

Runs the promotion (`promote_verification_results_for_job`) with the LIVE binding step
(`private/public.d10_bind_orphan_expression_items_v1`), `upsert_expression_catalog`, `normalize_expression_key`,
`d10_expression_lemma_identity_v1` and the chain selector `d10_family_enrichment_items_page_v1` +
`private.d10_expression_item_enrichable_v2` (texts from analysis-matrix/db-live/functions) on local PostgreSQL 16.
Stubbed (NOT under test): the admission decision (always allow), the publication of expression cards, the card ranks.

Order: schema.sql (C-1206-03 harness) → complete.sql (private.d10_item_checks_complete_v1) → extra_schema.sql →
the db-live function files above → migration 20261206190000 (C-1206-03, promotion v14) → [migration 20261206230000,
C-1206-07, promotion v15] → t_route.sql (without C-1206-07: `psql -v skip_v3=1`).

Result 06.12.2026:

| run | promotion | expression_id | lexeme_id | stage | result | catalog card = existing card | in expression chains |
|---|---|---|---|---|---|---|---|
| V0 binding off | v14 | no | yes | semantic_audit | promoted (history: word card past every chain) | no | no |
| V1 catalog exists (dra inn) | v14 / v15 | yes | no | semantic_audit | expression_promoted | yes | yes |
| V2 no catalog (holde seg inne) | v14 / v15 | yes | no | semantic_audit | expression_promoted | yes | yes |
| V0 binding off | v15 | no | no | admission_gate | not_promoted, EXPRESSION_ROUTE_MISSING | no | no |
| V3 binding off + a word of the same page | v15 | expression: listed EXPRESSION_ROUTE_MISSING; word `hus`: promoted | | | | | |

Not covered here: the full admission decision and the publication (stubs); get_job_problem_items_v1 (needs the whole
schema) - its two new reasons are checked by text in the migration's final check.
