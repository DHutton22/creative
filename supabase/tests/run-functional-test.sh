#!/usr/bin/env bash
set -euo pipefail

# ============================================================
# CREATIVE COMPOSITES
# COMPLIANCE RELEASE FUNCTIONAL TEST
#
# Environment: Supabase Local ONLY
# Branch: release/compliance-live
# ============================================================

export PGHOST=127.0.0.1
export PGPORT=54322
export PGUSER=postgres
export PGDATABASE=postgres

echo "=========================================="
echo "Creative Composites Compliance Validation"
echo "=========================================="

# ============================================================
# 1. LOAD PRODUCTION-SHAPED TEST SCHEMA
# ============================================================

echo "Loading production-shaped test schema"

psql -v ON_ERROR_STOP=1 \
  -f supabase/tests/production-shape-test-baseline.sql

# ============================================================
# 2. APPLY TEST-ONLY DEFAULTS
# ============================================================

echo "Applying test-only database defaults"

psql -v ON_ERROR_STOP=1 \
  -f supabase/tests/production-shape-defaults-test-only.sql

# ============================================================
# 3. CREATE COMPLIANCE TABLES
# ============================================================

echo "Creating compliance test schema"

psql -v ON_ERROR_STOP=1 \
  -f supabase/tests/compliance-test-schema.sql

# ============================================================
# 4. ADD COMPLIANCE DEPENDENCIES
# ============================================================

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

# ============================================================
# 5. INSTALL MISSING TEST-ONLY TABLES AND CONSTRAINTS
# ============================================================

echo "Installing missing test-only dependencies"

psql -v ON_ERROR_STOP=1 <<'SQL'

BEGIN;

-- Checklist answers required by completion validation.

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

-- Prevent duplicate answers for the same checklist item.

CREATE UNIQUE INDEX IF NOT EXISTS
checklist_answers_run_item_unique
ON public.checklist_answers (
    run_id,
    item_id
);

-- Scheduling timezone.

ALTER TABLE public.compliance_schedule_versions
ADD COLUMN IF NOT EXISTS timezone text
NOT NULL DEFAULT 'Europe/London';

-- Ensure obligations cannot be generated twice.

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

echo "Test-only dependencies installed"

# ============================================================
# 6. VERIFY RELEASE MIGRATION EXISTS
# ============================================================

SQL_FILE="supabase/compliance_release_migration.sql"

if [[ ! -s "$SQL_FILE" ]]; then

    echo "ERROR: Missing or empty migration file:"
    echo "$SQL_FILE"

    echo "Available SQL files:"

    find supabase -maxdepth 2 -name "*.sql" -print

    exit 1

fi

# ============================================================
# 7. LOAD CONSOLIDATED COMPLIANCE RELEASE MIGRATION
# ============================================================

echo "Loading consolidated compliance release migration"

psql -v ON_ERROR_STOP=1 \
    -f "$SQL_FILE"

echo "Compliance release migration loaded"

# ============================================================
# 8. RUN FUNCTIONAL TRANSACTION TESTS
# ============================================================

echo "Running compliance functional transaction tests"

psql -v ON_ERROR_STOP=1 \
    -f supabase/tests/compliance-functional-test.sql

# ============================================================
# 9. SUCCESS
# ============================================================

echo "=========================================="
echo "COMPLIANCE VALIDATION COMPLETED"
echo "=========================================="
