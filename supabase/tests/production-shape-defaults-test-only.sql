-- TEST-ONLY default corrections for the production-shape fixture.
-- These defaults are supported by observed required columns and test failures.
-- This is NOT a production migration and does not alter production Supabase.
BEGIN;
ALTER TABLE public.users
  ALTER COLUMN created_at SET DEFAULT now(),
  ALTER COLUMN updated_at SET DEFAULT now();
ALTER TABLE public.machines
  ALTER COLUMN status SET DEFAULT 'available',
  ALTER COLUMN risk_category SET DEFAULT 'normal',
  ALTER COLUMN created_at SET DEFAULT now(),
  ALTER COLUMN updated_at SET DEFAULT now();
-- Production (supabase/schema.sql) defines these defaults on checklist_runs;
-- the catalog-shape fixture drops default expressions, so restore them here.
ALTER TABLE public.checklist_runs
  ALTER COLUMN id SET DEFAULT gen_random_uuid(),
  ALTER COLUMN status SET DEFAULT 'in_progress',
  ALTER COLUMN started_at SET DEFAULT now(),
  ALTER COLUMN supervisor_override SET DEFAULT false;
COMMIT;
