#!/usr/bin/env bash
set -euo pipefail
export PGHOST=127.0.0.1 PGPORT=54322 PGUSER=postgres PGDATABASE=postgres
psql -v ON_ERROR_STOP=1 -f supabase/tests/production-shape-test-baseline.sql
# Compliance prototype creates only the four new compliance tables.
psql -v ON_ERROR_STOP=1 -f supabase/tests/compliance-test-schema.sql
# Add schema fields already deployed in live Supabase but absent in prototype.
psql -v ON_ERROR_STOP=1 <<'SQL'
ALTER TABLE public.checklist_runs ADD COLUMN IF NOT EXISTS obligation_id uuid REFERENCES public.compliance_obligations(id);
ALTER TABLE public.compliance_schedule_versions ADD COLUMN IF NOT EXISTS schedule_mode text NOT NULL DEFAULT 'fixed_schedule';
ALTER TABLE public.compliance_schedule_versions ADD COLUMN IF NOT EXISTS operating_weekdays smallint[] NOT NULL DEFAULT ARRAY[1,2,3,4,5]::smallint[];
CREATE OR REPLACE FUNCTION public.get_user_role(p_user_id uuid)
RETURNS public.user_role LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $$ SELECT role FROM public.users WHERE id=p_user_id $$;
SQL
# Fail if the candidate is absent, never silently fall back to another file.
SQL_FILE=supabase/01_authorised_start_completion_CANDIDATE.sql
test -s "$SQL_FILE"
psql -v ON_ERROR_STOP=1 -f "$SQL_FILE"
psql -v ON_ERROR_STOP=1 <<'SQL'
DO $$
BEGIN
 IF (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
     WHERE n.nspname='public' AND p.proname IN
     ('generate_compliance_obligations','start_checklist_run_with_compliance','complete_checklist_run_with_compliance')) <> 3 THEN
  RAISE EXCEPTION 'Expected all three runtime functions';
 END IF;
END $$;
SQL
echo 'PASS: runtime SQL installed in isolated schema-shape fixture (not production authorization validation)'
