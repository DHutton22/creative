#!/usr/bin/env bash
set -euo pipefail
# Local disposable PostgreSQL only. No Supabase project or host port is used.
name="creative-wc-test-$$"
docker run -d --rm --name "$name" --network none -e POSTGRES_PASSWORD=synthetic-test-only postgres:17-alpine >/dev/null
trap 'docker stop "$name" >/dev/null' EXIT
for _ in {1..60}; do
  if docker exec "$name" pg_isready -U postgres >/dev/null 2>&1; then break; fi
  sleep 1
done
docker exec "$name" pg_isready -U postgres >/dev/null
for file in \
  supabase/tests/work-centre-bootstrap.sql \
  supabase/tests/production-shape-test-baseline.sql \
  supabase/tests/production-shape-defaults-test-only.sql \
  supabase/tests/work-centre-fixture.sql \
  supabase/compliance_release_migration.sql \
  supabase/work_centre_ownership.sql \
  supabase/tests/work-centre-ownership-test.sql \
  supabase/tests/work-centre-rollback-before.sql \
  supabase/work_centre_ownership_rollback.sql \
  supabase/tests/work-centre-rollback-test.sql; do
  echo "Running $file"
  docker exec -i "$name" psql -q -U postgres -d postgres -v ON_ERROR_STOP=1 < "$file"
done
