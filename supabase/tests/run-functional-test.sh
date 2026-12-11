#!/usr/bin/env bash
set -euo pipefail
export PGHOST=127.0.0.1 PGPORT=54322 PGUSER=postgres PGDATABASE=postgres
# These commands deliberately fail fast if a dependency is missing.
psql -v ON_ERROR_STOP=1 -f supabase/tests/production-shape-test-baseline.sql
psql -v ON_ERROR_STOP=1 -f supabase/tests/compliance-test-schema.sql
psql -v ON_ERROR_STOP=1 <<'SQL'
ALTER TABLE public.checklist_runs ADD COLUMN IF NOT EXISTS obligation_id uuid REFERENCES public.compliance_obligations(id);
ALTER TABLE public.compliance_schedule_versions ADD COLUMN IF NOT EXISTS schedule_mode text NOT NULL DEFAULT 'fixed_schedule';
ALTER TABLE public.compliance_schedule_versions ADD COLUMN IF NOT EXISTS operating_weekdays smallint[] NOT NULL DEFAULT ARRAY[1,2,3,4,5]::smallint[];
CREATE OR REPLACE FUNCTION public.get_user_role(p_user_id uuid)
RETURNS public.user_role LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $$ SELECT role FROM public.users WHERE id=p_user_id $$;
SQL
# Use the exact coordinated release candidate, not an earlier stub.
SQL_FILE=supabase/01_authorised_start_completion_CANDIDATE.sql
test -s "$SQL_FILE"
psql -v ON_ERROR_STOP=1 -f "$SQL_FILE"
psql -v ON_ERROR_STOP=1 -f supabase/tests/compliance-functional-test.sql
