# C-1123-29 card identity - local test (no production data)

Run on a local Postgres 16 (not on Supabase):

    createdb t29
    psql -d t29 -f 00_schema.sql      # minimal tables with the real column names
    psql -d t29 -f 01_live.sql        # live texts of the guards used (export 465, 25.11)
    psql -d t29 -f 02_data.sql        # cases from query 715 (loaded without triggers, as old data)
    psql -d t29 -f ../../../supabase/migrations/20261125130000_d10_card_identity_v1.sql
    psql -d t29 -f 03_apply_checks.sql
    psql -d t29 -f 04_restore_hook.sql
    # R1f alone: fresh db, 00-02 + migration, then 05_r1f.sql (dry run) before 03

Expected (25.11): dry run = 7 cases (glede seg, i tillegg til, drøy, tjukk, bryr, gleder, lys adverb), 8 with 05_r1f
(+ bryr seg om; vær så god and sette på untouched); sette, la,
kul adverb and the homograph bok II untouched; progress bryr -> bry, gleder (2) kept over glede (1); second run 0;
bryr restored when it gets its own article, lys adverb restored when a later analysis confirms it; framstille
created in a job is hidden by the job-end hook; a failing sweep never breaks the refresh.
