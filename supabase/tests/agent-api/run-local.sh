#!/usr/bin/env bash
# Bouwt een lege lokale testdatabase, past migratie 043 toe en draait de
# integratietest. Alleen lokaal: de wachtwoorden hieronder bestaan nergens anders.
# Vereist: een lokale Postgres (superuser via `sudo -u postgres` of `su postgres`) en deno.
set -euo pipefail
cd "$(dirname "$0")/../../.."
DB=agent_api_test
asroot() { su postgres -c "$*"; }
asroot "dropdb --if-exists $DB" >/dev/null
asroot "createdb $DB"
asroot "psql -q -v ON_ERROR_STOP=1 -d $DB -f supabase/tests/agent-api/local-setup.sql" >/dev/null
PGPASSWORD=local-only psql -h 127.0.0.1 -U supa_postgres -d $DB -v ON_ERROR_STOP=1 -q \
  -f supabase/migrations/043_agent_read_api.sql 2>&1 | grep -v NOTICE || true
asroot "psql -q -d $DB -c \"alter role agent_api_reader password 'local-reader'; alter role agent_api_logger password 'local-logger';\""
export TEST_ADMIN_DB_URL="postgres://supa_postgres:local-only@127.0.0.1:5432/$DB"
export AGENT_API_READ_DB_URL="postgres://agent_api_reader:local-reader@127.0.0.1:5432/$DB"
export AGENT_API_LOG_DB_URL="postgres://agent_api_logger:local-logger@127.0.0.1:5432/$DB"
DENO="${DENO:-deno}"
"$DENO" test --allow-env --allow-net --allow-read --config supabase/functions/agent-api/deno.json \
  supabase/tests/agent-api/integration_test.ts "$@"
