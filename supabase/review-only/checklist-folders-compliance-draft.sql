-- REVIEW ONLY: proposed schema for folder organization and auditable recurring-check compliance.
-- DO NOT RUN against any database. No migration, backfill, production connection, or live data change is authorized.
-- This is a design draft to review and test against a separate development database only after approval.
-- Additive intent: preserve existing templates/runs and their JSON definitions; no historical rows are rewritten here.

-- Checklist folders support arbitrarily nested hierarchy. Existing templates stay unfiled (folder_id NULL).
CREATE TABLE IF NOT EXISTS public.checklist_folders (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL CHECK (length(trim(name)) > 0),
  parent_id UUID REFERENCES public.checklist_folders(id) ON DELETE RESTRICT,
  created_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
ALTER TABLE public.checklist_templates
  ADD COLUMN IF NOT EXISTS folder_id UUID REFERENCES public.checklist_folders(id) ON DELETE SET NULL;
CREATE INDEX IF NOT EXISTS idx_checklist_templates_folder ON public.checklist_templates(folder_id);

-- One independently configurable schedule per checklist template.
-- fixed_anchor: generate occurrences from anchor_date at the stated cadence, regardless of completions.
-- previous_completion: next period is anchored to the prior completed obligation/run; first occurrence uses anchor_date.
CREATE TABLE IF NOT EXISTS public.checklist_schedule_settings (
  template_id UUID PRIMARY KEY REFERENCES public.checklist_templates(id) ON DELETE RESTRICT,
  frequency TEXT NOT NULL CHECK (frequency IN (
    'every_shift', 'daily', 'weekly', 'monthly', 'quarterly', 'biannual', 'annual'
  )),
  schedule_mode TEXT NOT NULL DEFAULT 'fixed_anchor'
    CHECK (schedule_mode IN ('fixed_anchor', 'previous_completion')),
  anchor_date DATE NOT NULL,
  due_time TIME NOT NULL DEFAULT TIME '23:59:59',
  timezone TEXT NOT NULL DEFAULT 'UTC',
  week_starts_on SMALLINT NOT NULL DEFAULT 1 CHECK (week_starts_on BETWEEN 0 AND 6),
  effective_from DATE NOT NULL DEFAULT CURRENT_DATE,
  created_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  updated_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Operating shifts define actual expected occurrences for every_shift frequency.
-- Scope each shift to a work centre and optionally a single machine; record local schedule and timezone.
CREATE TABLE IF NOT EXISTS public.operating_shifts (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL CHECK (length(trim(name)) > 0),
  work_centre_id UUID NOT NULL REFERENCES public.work_centres(id) ON DELETE RESTRICT,
  machine_id UUID REFERENCES public.machines(id) ON DELETE RESTRICT,
  starts_at_local TIME NOT NULL,
  ends_at_local TIME NOT NULL,
  timezone TEXT NOT NULL,
  operating_weekdays SMALLINT[] NOT NULL DEFAULT ARRAY[1,2,3,4,5]::SMALLINT[],
  valid_from DATE NOT NULL DEFAULT CURRENT_DATE,
  valid_until DATE,
  active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CHECK (valid_until IS NULL OR valid_until >= valid_from),
  CHECK (cardinality(operating_weekdays) > 0),
  CHECK (starts_at_local <> ends_at_local)
);
CREATE INDEX IF NOT EXISTS idx_operating_shifts_work_centre ON public.operating_shifts(work_centre_id, active);
CREATE INDEX IF NOT EXISTS idx_operating_shifts_machine ON public.operating_shifts(machine_id, active);

-- Link templates that run every shift to the configured shifts. A template's frequency remains its own setting.
CREATE TABLE IF NOT EXISTS public.checklist_schedule_shifts (
  template_id UUID NOT NULL REFERENCES public.checklist_schedule_settings(template_id) ON DELETE CASCADE,
  shift_id UUID NOT NULL REFERENCES public.operating_shifts(id) ON DELETE RESTRICT,
  PRIMARY KEY (template_id, shift_id)
);

-- Durable ledger: one row per check that should have occurred for a template, machine, and period/shift.
-- For every_shift, period_key includes the scheduled shift occurrence; e.g. local date + shift id.
-- For other cadences, period_key represents the configured fixed or previous-completion period.
-- Read dashboards from this ledger, not by adding assignments and runs: references on a single obligation
-- ensure a run and an assignment can never count as two separate expected checks.
CREATE TABLE IF NOT EXISTS public.checklist_obligations (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  template_id UUID NOT NULL REFERENCES public.checklist_templates(id) ON DELETE RESTRICT,
  machine_id UUID NOT NULL REFERENCES public.machines(id) ON DELETE RESTRICT,
  shift_id UUID REFERENCES public.operating_shifts(id) ON DELETE RESTRICT,
  frequency TEXT NOT NULL CHECK (frequency IN (
    'every_shift', 'daily', 'weekly', 'monthly', 'quarterly', 'biannual', 'annual'
  )),
  period_key TEXT NOT NULL,
  due_at TIMESTAMPTZ NOT NULL,
  status TEXT NOT NULL DEFAULT 'outstanding' CHECK (status IN (
    'outstanding', 'completed_on_time', 'completed_late', 'resolved', 'excluded'
  )),
  completed_at TIMESTAMPTZ,
  completed_run_id UUID REFERENCES public.checklist_runs(id) ON DELETE SET NULL,
  resolution_reason TEXT,
  resolved_at TIMESTAMPTZ,
  resolved_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (template_id, machine_id, period_key),
  CHECK ((status NOT IN ('completed_on_time', 'completed_late')) OR completed_at IS NOT NULL),
  CHECK ((status NOT IN ('resolved', 'excluded')) OR
    (resolved_at IS NOT NULL AND length(trim(COALESCE(resolution_reason, ''))) > 0))
);
CREATE INDEX IF NOT EXISTS idx_checklist_obligations_due_status ON public.checklist_obligations(due_at, status);
CREATE INDEX IF NOT EXISTS idx_checklist_obligations_machine_due ON public.checklist_obligations(machine_id, due_at);
CREATE INDEX IF NOT EXISTS idx_checklist_obligations_template_due ON public.checklist_obligations(template_id, due_at);

-- Link assignments and runs to an expected obligation. Several assignments/retries may reference one obligation;
-- the dashboard counts the obligation once. Existing optional command-center tables may not yet be installed,
-- so these ALTER statements belong in a follow-up migration after checking the actual dev schema.
-- ALTER TABLE public.checklist_assignments ADD COLUMN obligation_id UUID REFERENCES public.checklist_obligations(id) ON DELETE SET NULL;
-- ALTER TABLE public.checklist_runs ADD COLUMN obligation_id UUID REFERENCES public.checklist_obligations(id) ON DELETE SET NULL;
-- CREATE INDEX ... ON checklist_assignments(obligation_id);
-- CREATE INDEX ... ON checklist_runs(obligation_id);
-- Completion service must atomically set the obligation's completed_run_id/completed_at/status based on
-- completed_at <= due_at (on-time) versus completed_at > due_at (late), while retaining retry runs as references.

-- Record formal exclusions with scope, effective period, reason, and author; do not delete obligation history.
-- Machine-out-of-service exclusions can suppress all checklists for that machine; checklist-suspension exclusions
-- affect only the selected template. A generator must not create expected occurrences during a matching exclusion.
CREATE TABLE IF NOT EXISTS public.checklist_schedule_exclusions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  exclusion_type TEXT NOT NULL CHECK (exclusion_type IN ('machine_out_of_service', 'checklist_suspended')),
  machine_id UUID NOT NULL REFERENCES public.machines(id) ON DELETE RESTRICT,
  template_id UUID REFERENCES public.checklist_templates(id) ON DELETE RESTRICT,
  starts_at TIMESTAMPTZ NOT NULL,
  ends_at TIMESTAMPTZ,
  reason TEXT NOT NULL CHECK (length(trim(reason)) > 0),
  recorded_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CHECK (ends_at IS NULL OR ends_at > starts_at),
  CHECK ((exclusion_type = 'machine_out_of_service' AND template_id IS NULL)
      OR (exclusion_type = 'checklist_suspended' AND template_id IS NOT NULL))
);
CREATE INDEX IF NOT EXISTS idx_checklist_exclusions_machine_dates
  ON public.checklist_schedule_exclusions(machine_id, starts_at, ends_at);

-- Append-only resolution events preserve the original missed obligation and every authorized decision.
CREATE TABLE IF NOT EXISTS public.checklist_obligation_events (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  obligation_id UUID NOT NULL REFERENCES public.checklist_obligations(id) ON DELETE RESTRICT,
  action TEXT NOT NULL CHECK (action IN ('resolved', 'excluded', 'reopened')),
  reason TEXT NOT NULL CHECK (length(trim(reason)) > 0),
  recorded_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  recorded_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_checklist_obligation_events_obligation ON public.checklist_obligation_events(obligation_id, recorded_at);

-- RLS policies are draft and require review against the actual roles and existing policies.
ALTER TABLE public.checklist_folders ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.checklist_schedule_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.operating_shifts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.checklist_schedule_shifts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.checklist_obligations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.checklist_schedule_exclusions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.checklist_obligation_events ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Authenticated users can view checklist folders" ON public.checklist_folders;
CREATE POLICY "Authenticated users can view checklist folders" ON public.checklist_folders
  FOR SELECT TO authenticated USING (true);
DROP POLICY IF EXISTS "Admins and supervisors manage checklist folders" ON public.checklist_folders;
CREATE POLICY "Admins and supervisors manage checklist folders" ON public.checklist_folders
  FOR ALL TO authenticated USING (
    EXISTS (SELECT 1 FROM public.users WHERE id = auth.uid() AND role IN ('admin', 'supervisor'))
  ) WITH CHECK (
    EXISTS (SELECT 1 FROM public.users WHERE id = auth.uid() AND role IN ('admin', 'supervisor'))
  );

-- Outstanding design decisions before implementation/migration:
-- 1) Confirm operational timezone, shift calendars, overnight shifts, and cadence boundary rules.
-- 2) Decide how a checklist template is assigned to machines (machine_id-specific vs generic templates).
-- 3) Design an idempotent obligation generator and completion/linking transaction; do not backfill by changing old runs.
-- 4) Review all RLS for the existing installations, including availability of public.work_centres and command-center tables.
-- 5) Test migration, recurring boundary cases, exclusions, double-link/deduplication, and historical reporting on a disposable dev project.
-- This file is a proposal only. No SQL statements in it have been executed.
