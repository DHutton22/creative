#!/usr/bin/env bash
set -euo pipefail

export PGHOST=127.0.0.1
export PGPORT=54322
export PGUSER=postgres
export PGDATABASE=postgres

# 1. Load production-shaped test schema
psql -v ON_ERROR_STOP=1 \
  -f supabase/tests/production-shape-test-baseline.sql

# 2. Apply test-only database defaults
psql -v ON_ERROR_STOP=1 \
  -f supabase/tests/production-shape-defaults-test-only.sql

# 3. Create compliance tables
psql -v ON_ERROR_STOP=1 \
  -f supabase/tests/compliance-test-schema.sql

# 4. Add required compliance dependencies
psql -v ON_ERROR_STOP=1 <<'SQL'
ALTER TABLE public.checklist_runs
ADD COLUMN IF NOT EXISTS obligation_id uuid
REFERENCES public.compliance_obligations(id);

ALTER TABLE public.compliance_schedule_versions
ADD COLUMN IF NOT EXISTS schedule_mode text
NOT NULL DEFAULT 'fixed_schedule';

ALTER TABLE public.compliance_schedule_versions
ADD COLUMN IF NOT EXISTS operating_weekdays smallint[]
NOT NULL DEFAULT ARRAY[1,2,3,4,5]::smallint[];

CREATE OR REPLACE FUNCTION public.get_user_role(p_user_id uuid)
RETURNS public.user_role
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path=''
AS $$
SELECT role
FROM public.users
WHERE id=p_user_id
$$;
SQL

# 5. Load the corrected release migration
SQL_FILE="supabase/compliance_release_migration.sql"

if [[ ! -s "$SQL_FILE" ]]; then
    echo "ERROR: Missing or empty migration file: $SQL_FILE"
    echo "Available SQL files:"
    find supabase -maxdepth 2 -name "*.sql" -print
    exit 1
fi

echo "Loading consolidated compliance release migration"
psql -v ON_ERROR_STOP=1 -f "$SQL_FILE"

# 6. Run functional transaction tests
echo "Running compliance functional tests"
psql -v ON_ERROR_STOP=1 \
  -f supabase/tests/compliance-functional-test.sql

echo "Compliance functional tests completed successfully"
