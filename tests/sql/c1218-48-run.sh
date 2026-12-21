#!/usr/bin/env bash
# C-1218-48: runs the M407 basis checks on a local PostgreSQL for given function files.
# usage: c1218-48-run.sh "<psql connection args>" <functions.sql>...   (a throwaway database: it is wiped)
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); conn=$1; shift
psql $conn -q -v ON_ERROR_STOP=1 -c "drop schema if exists public cascade; drop schema if exists private cascade; create schema public;
  do \$\$begin if not exists (select 1 from pg_roles where rolname='anon') then create role anon; end if;
  if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated; end if; end\$\$;"
psql $conn -q -v ON_ERROR_STOP=1 -f "$here/c1218-48-schema.sql"
for f in "$@"; do psql $conn -q -v ON_ERROR_STOP=1 -f "$f"; done
psql $conn -q -v ON_ERROR_STOP=1 -f "$here/c1218-48-fixture.sql"
psql $conn -tA -v ON_ERROR_STOP=1 -f "$here/c1218-48-assert.sql"
