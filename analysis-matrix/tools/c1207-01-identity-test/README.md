# C-1207-01 — behaviour test of the SQL part (local PostgreSQL 16)

base.sql = the minimal live shapes the migration touches (lexemes, naob_article_cache, naob_expression_glosses,
private.naob_gloss_publications_v1, private.d10_naob_homograph_cards_v1, history_v2, merge links; stubs for the prune
functions, get_job_problem_items_v1 and d10_publish_naob_glosses_v1 so the archive step runs). Then the migration
20261207120000, then:

    psql -d c1207 -f t1.sql     # publication v2
    psql -d c1207 -f t2.sql     # R9 moves, recheck questions
    psql -d c1207 -f t3a.sql &  psql -d c1207 -f t3b.sql   # two divisions at once

Result 07.12.2026:
- migration: 6 checks t;
- t1: verb snapshot then noun snapshot of fare_2 -> the verb row superseded (part_of_speech_differs), the noun row with
  its link (løpe, 53368201) current; an edited article (same headword / part of speech) supersedes nothing; a former
  snapshot without a recorded identity (egg_2) supersedes nothing;
- t2: move to an address whose decision stays -> target_taken, nothing changed; swap x_2 <-> x_3 + move x_5 -> x_6 in one
  call -> rebound, card ids kept, 3 history rows, the R8 hide link follows (x_6); the same call again -> already_rebound,
  no new history; recheck open / close by address;
- t3: A rebound (holding the lock 2 s), B -> already_rebound; one history row.

C-1207-01b (migration 20261207150000 after 20261207120000):

    psql -d c1207 -f t4.sql     # current rows for generation, supersede of moved expression rows
    psql -d c1207 -f t5.sql     # search answer reused within an analysis

Result 07.12.2026: 3 checks t; t4 - current rows: fare_1 (found), fare_9 (still reproduced there), legacy_1 (address
without publication); the old fare_3 row of «fare feil» marked naob_expression_found_elsewhere:fare_1, «gå feil» on
fare_3 untouched (another expression), fare_9 untouched; a found row that is not current -> refused; t5 - an answer
fetched after the job start is reused, an older one is not.
