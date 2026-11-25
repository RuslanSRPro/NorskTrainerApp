# C-1123-31 SQL test (local Postgres 16)
Run after the C-1123-29 chain (../c1123-29-test: 00_schema, 01_live, 02_data, migration 20261125130000), then
migration 20261125150000, then 03, 04, 05 of that chain, then 06_variants.sql here.
Expected in 06: would_hide R1 "bli skilt" -> "[være|bli] skilt" (spelling_of_entry_with_alternatives) and
"få|ha fram" -> "[få|ha] fram". 03-05 give the same output as without 20261125150000.
Checked by hand on 25.11 (transaction, rolled back): "bli skilt" with its own catalog entry stays; after apply,
adding that catalog entry -> the sweep restores "bli skilt" (expression_identity_differs).
