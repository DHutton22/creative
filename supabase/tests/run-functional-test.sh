#!/usr/bin/env bash
set -euo pipefail

# ============================================================
# CREATIVE COMPOSITES
# COMPLIANCE RELEASE FUNCTIONAL TEST
# Supabase Local ONLY
# ============================================================

export PGHOST=127.0.0.1
export PGPORT=54322
export PGUSER=postgres
export PGDATABASE=postgres

node -e '
const fs = require("node:fs");
const cases = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
if (!Array.isArray(cases) || cases.length === 0) {
  throw new Error("failure_cases fixture must be a non-empty array");
}
' supabase/tests/failure-parity-cases.json

psql() {
  echo "Progress: running database command (120s timeout)" >&2
  command timeout 120 psql "$@"
}

stage2_test_db="stage2_failure_test_${BASHPID}"
stage2_test_db_created=false
stage2_race_log=""
cleanup_stage2_test_db() {
  local test_status=$?
  local cleanup_status=0
  trap - EXIT

  if [[ "$stage2_test_db_created" == "true" ]]; then
    psql -d postgres -v ON_ERROR_STOP=1 \
      -c "DROP DATABASE IF EXISTS \"$stage2_test_db\" WITH (FORCE)" >/dev/null || cleanup_status=$?
  fi
  if [[ -n "$stage2_race_log" ]]; then rm -f -- "$stage2_race_log"; fi
  if [[ "$test_status" -eq 0 && "$cleanup_status" -ne 0 ]]; then
    exit "$cleanup_status"
  fi
  exit "$test_status"
}
trap cleanup_stage2_test_db EXIT

echo "=========================================="
echo "Creative Composites Compliance Validation"
echo "=========================================="

# The workflow provisions a new Supabase Local project for each run. Refuse
# stale/shared databases before creating schema or committing race fixtures.
fresh_database="$(psql -d postgres -v ON_ERROR_STOP=1 -Atc "
  SELECT to_regclass('public.checklist_runs') IS NULL
     AND to_regclass('public.users') IS NULL
     AND NOT EXISTS (
       SELECT 1 FROM auth.users
       WHERE id = 'e1000000-0000-4000-8000-000000000001'
     );
")"
if [[ "$fresh_database" != "t" ]]; then
  echo "ERROR: expected a freshly provisioned, disposable Supabase Local database; refusing to alter existing data." >&2
  exit 1
fi

# 1. Load production-shaped test schema
echo "Loading production-shaped test schema"

psql -v ON_ERROR_STOP=1 \
  -f supabase/tests/production-shape-test-baseline.sql

# 2. Apply test-only database defaults
echo "Applying test-only database defaults"

psql -v ON_ERROR_STOP=1 \
  -f supabase/tests/production-shape-defaults-test-only.sql

# Synthetic run policies allow exercising the invoker RPC through RLS. They
# are not a substitute for reviewing the production policies.
psql -v ON_ERROR_STOP=1 <<'SQL'
CREATE POLICY compliance_test_read_own_runs ON public.checklist_runs
  FOR SELECT TO authenticated USING (user_id = auth.uid());
CREATE POLICY compliance_test_create_own_runs ON public.checklist_runs
  FOR INSERT TO authenticated WITH CHECK (user_id = auth.uid());
CREATE POLICY compliance_test_update_own_runs ON public.checklist_runs
  FOR UPDATE TO authenticated USING (user_id = auth.uid()) WITH CHECK (user_id = auth.uid());
SQL

# 3. Create compliance tables
echo "Creating compliance test schema"

psql -v ON_ERROR_STOP=1 \
  -f supabase/tests/compliance-test-schema.sql

# 4. Add compliance dependencies
echo "Installing compliance dependencies"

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

CREATE OR REPLACE FUNCTION public.get_user_role(
    p_user_id uuid
)
RETURNS public.user_role
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path=''
AS $$
    SELECT role
    FROM public.users
    WHERE id = p_user_id
$$;

SQL

# 5. Install test-only dependencies
echo "Installing missing test-only dependencies"

psql -v ON_ERROR_STOP=1 <<'SQL'

BEGIN;

CREATE TABLE IF NOT EXISTS public.checklist_answers (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    run_id uuid NOT NULL
        REFERENCES public.checklist_runs(id)
        ON DELETE CASCADE,
    section_id text,
    item_id text NOT NULL,
    value jsonb,
    comment text,
    photo_url text,
    answered_at timestamptz DEFAULT now()
);

CREATE UNIQUE INDEX IF NOT EXISTS
checklist_answers_run_item_unique
ON public.checklist_answers(run_id, item_id);

ALTER TABLE public.checklist_answers ENABLE ROW LEVEL SECURITY;
CREATE POLICY compliance_test_manage_own_answers ON public.checklist_answers
  FOR ALL TO authenticated
  USING (EXISTS (
    SELECT 1 FROM public.checklist_runs
    WHERE checklist_runs.id = checklist_answers.run_id AND checklist_runs.user_id = auth.uid()
  ))
  WITH CHECK (EXISTS (
    SELECT 1 FROM public.checklist_runs
    WHERE checklist_runs.id = checklist_answers.run_id AND checklist_runs.user_id = auth.uid()
  ));

ALTER TABLE public.compliance_schedule_versions
ADD COLUMN IF NOT EXISTS timezone text
NOT NULL DEFAULT 'Europe/London';

CREATE TABLE IF NOT EXISTS public.compliance_obligation_events (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    obligation_id uuid NOT NULL
        REFERENCES public.compliance_obligations(id)
        ON DELETE CASCADE,
    action text NOT NULL,
    reason text,
    actor_id uuid,
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS
compliance_obligation_events_obligation_idx
ON public.compliance_obligation_events(obligation_id);

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM pg_constraint
        WHERE conrelid =
            'public.compliance_obligations'::regclass
        AND contype = 'u'
        AND pg_get_constraintdef(oid)
            LIKE '%schedule_version_id%machine_id%occurrence_key%'
    ) THEN

        ALTER TABLE public.compliance_obligations
        ADD CONSTRAINT compliance_test_obligation_unique
        UNIQUE (
            schedule_version_id,
            machine_id,
            occurrence_key
        );

    END IF;
END $$;

COMMIT;

SQL

# 6. Verify all required tables exist
echo "Verifying compliance dependencies"

psql -v ON_ERROR_STOP=1 <<'SQL'

DO $$
DECLARE
    missing_tables text;
BEGIN

    SELECT string_agg(table_name, ', ')
    INTO missing_tables
    FROM (
        VALUES
            ('compliance_obligations'),
            ('compliance_schedule_versions'),
            ('compliance_schedule_machines'),
            ('compliance_obligation_events'),
            ('checklist_answers')
    ) AS required(table_name)
    WHERE to_regclass(
        'public.' || table_name
    ) IS NULL;

    IF missing_tables IS NOT NULL THEN
        RAISE EXCEPTION
            'Missing required tables: %',
            missing_tables;
    END IF;

    RAISE NOTICE
        'PASS: All required compliance tables exist';

END $$;

SQL

echo "Test-only dependencies installed"

# 7. Verify release migration exists
SQL_FILE="supabase/compliance_release_migration.sql"

if [[ ! -s "$SQL_FILE" ]]; then
    echo "ERROR: Missing or empty migration file: $SQL_FILE"
    echo "Available SQL files:"
    find supabase -maxdepth 2 -name "*.sql" -print
    exit 1
fi

# 8. Load consolidated migration
echo "Loading consolidated compliance release migration"

psql -v ON_ERROR_STOP=1 \
    -f "$SQL_FILE"

echo "Compliance release migration loaded"

# Install the actual command-center trigger and test the legacy failure and fix.
echo "Installing command-center activity trigger"
psql -v ON_ERROR_STOP=1 -f supabase/command-center-tables.sql
echo "Testing activity trigger search path regression"
psql -v ON_ERROR_STOP=1 -f supabase/tests/activity-trigger-search-path-test.sql
echo "Applying activity trigger hotfix for the remaining functional tests"
psql -1 -v ON_ERROR_STOP=1 -f supabase/hotfix_log_activity_search_path.sql

# 9. Install the default-off Stage 2 guard in the isolated database
echo "Installing default-off Stage 2 failure-comment guard"

psql -v ON_ERROR_STOP=1 \
    -f supabase/stage2_failure_comments.sql

echo "Installing Stage 2 ordered answer saves"
psql -v ON_ERROR_STOP=1 \
    -f supabase/stage2_ordered_answer_saves.sql

psql -v ON_ERROR_STOP=1 <<'SQL'
DO $$
BEGIN
  IF (SELECT enabled FROM public.stage2_feature_settings
      WHERE name = 'require_failure_comments') IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'Stage 2 failure-comment enforcement must default off';
  END IF;
END
$$;
SQL

# 10. Run functional transaction tests with the Stage 2 guard disabled
echo "Running compliance functional transaction tests"

psql -v ON_ERROR_STOP=1 \
    -f supabase/tests/compliance-functional-test.sql

# 11. Exercise the compliance RPC with failure-comment enforcement enabled
echo "Running Stage 2 compliance RPC integration tests"

psql -v ON_ERROR_STOP=1 \
    -f supabase/tests/stage2-compliance-integration-test.sql

echo "Testing concurrent saves in separate database sessions"
psql -v ON_ERROR_STOP=1 -f supabase/tests/stage2-save-race-setup.sql
stage2_race_log="$(mktemp)"
echo "Progress: starting delayed stale save"
psql -v ON_ERROR_STOP=1 >"$stage2_race_log" 2>&1 <<'SQL' &
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.role', 'authenticated', true);
SELECT set_config('request.jwt.claim.sub', 'e1000000-0000-4000-8000-000000000001', true);
DO $$
DECLARE deadline timestamptz := clock_timestamp() + interval '30 seconds';
BEGIN
  LOOP
    EXIT WHEN EXISTS (
      SELECT 1 FROM public.checklist_answers
      WHERE run_id = 'e4000000-0000-4000-8000-000000000001' AND item_id = 'q'
    );
    IF clock_timestamp() > deadline THEN RAISE EXCEPTION 'Timed out waiting for newer answer'; END IF;
    PERFORM pg_sleep(0.05);
  END LOOP;
END $$;
SELECT public.stage2_save_checklist_answer('e4000000-0000-4000-8000-000000000001',
  's', 'q', 'false', NULL, NULL, NULL, 'e5000000-0000-4000-8000-000000000001');
COMMIT;
SQL
stale_pid=$!
echo "Progress: saving the newer answer"
if ! psql -v ON_ERROR_STOP=1 <<'SQL'
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.role', 'authenticated', true);
SELECT set_config('request.jwt.claim.sub', 'e1000000-0000-4000-8000-000000000001', true);
SELECT public.stage2_save_checklist_answer('e4000000-0000-4000-8000-000000000001',
  's', 'q', 'true', 'latest comment', 'latest photo', NULL, 'e5000000-0000-4000-8000-000000000002');
COMMIT;
SQL
then
  wait "$stale_pid" || true
  exit 1
fi
echo "Progress: checking the delayed save was rejected"
set +e
wait "$stale_pid"
stale_status=$?
set -e
if [[ "$stale_status" -ne 3 ]] || ! grep -q 'Answer changed since it was loaded' "$stage2_race_log"; then
  echo "ERROR: Delayed stale save was not rejected as expected"
  cat "$stage2_race_log"
  exit 1
fi
psql -v ON_ERROR_STOP=1 <<'SQL'
DO $$
BEGIN
  IF (SELECT count(*) FROM public.checklist_answers
      WHERE run_id = 'e4000000-0000-4000-8000-000000000001' AND item_id = 'q') <> 1
     OR NOT EXISTS (
       SELECT 1 FROM public.checklist_answers
       WHERE run_id = 'e4000000-0000-4000-8000-000000000001' AND item_id = 'q'
         AND value = 'true'::jsonb AND comment = 'latest comment' AND photo_url = 'latest photo'
     ) THEN
    RAISE EXCEPTION 'Concurrent save did not preserve the newest answer';
  END IF;
  RAISE NOTICE 'PASS: concurrent sessions reject the delayed stale save';
END $$;
SQL

# 12. Run shared TypeScript/SQL parity cases in an isolated scratch database
echo "Running shared Stage 2 TypeScript/SQL parity cases"

psql -d postgres -v ON_ERROR_STOP=1 \
    -c "CREATE DATABASE \"$stage2_test_db\""
stage2_test_db_created=true
echo "Checking that missing parity fixtures fail"
set +e
missing_fixture_output="$(psql -d "$stage2_test_db" -v ON_ERROR_STOP=1 \
    -f supabase/tests/stage2-failure-comments-test.sql 2>&1)"
missing_fixture_status=$?
set -e
if [[ "$missing_fixture_status" -ne 3 || "$missing_fixture_output" != *"Missing required failure_cases fixture"* ]]; then
  echo "ERROR: Missing parity fixture did not produce the expected psql failure"
  echo "$missing_fixture_output"
  exit 1
fi
failure_cases="$(cat supabase/tests/failure-parity-cases.json)"
psql -d "$stage2_test_db" -v ON_ERROR_STOP=1 -v "failure_cases=$failure_cases" \
    -f supabase/tests/stage2-failure-comments-test.sql

echo "=========================================="
echo "COMPLIANCE AND STAGE 2 DATABASE VALIDATION COMPLETED"
echo "=========================================="
