-- CREATIVE COMPOSITES MACHINE CHECKLIST SYSTEM
-- REVIEW-ONLY design draft. DO NOT RUN ON PRODUCTION OR ANY LIVE DATABASE.
-- Prepared 2026-12-08. No SQL from this file has been executed.
-- This draft deliberately uses BEGIN ... ROLLBACK as an additional guard,
-- NOT as permission to run it. Requires independent schema/security review.
-- Existing checklist templates, runs, answers, and folder tables are not deleted.

BEGIN;

-- 1. Effective-dated schedule versions. Application must close old versions
-- rather than edit or delete them. An exclusion constraint prevents overlapping
-- effective date ranges for the same template.
CREATE TABLE public.checklist_schedule_versions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  template_id uuid NOT NULL REFERENCES public.checklist_templates(id) ON DELETE RESTRICT,
  version integer NOT NULL CHECK (version > 0),
  frequency text NOT NULL CHECK (frequency IN
    ('every_shift','daily','weekly','monthly','quarterly','biannual','annual')),
  schedule_mode text NOT NULL CHECK (schedule_mode IN ('fixed_schedule','previous_completion')),
  inspection_class text NOT NULL CHECK (inspection_class IN ('routine','safety_critical','statutory')),
  anchor_date date NOT NULL,
  due_local_time time NOT NULL DEFAULT TIME '16:00',
  timezone text NOT NULL DEFAULT 'Europe/London' CHECK (timezone = 'Europe/London'),
  operating_weekdays smallint[] NOT NULL DEFAULT ARRAY[1,2,3,4,5]::smallint[],
  effective_from date NOT NULL,
  effective_until date,
  created_by uuid REFERENCES public.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (template_id, version),
  UNIQUE (id, template_id),
  CHECK (effective_until IS NULL OR effective_until >= effective_from),
  CHECK (cardinality(operating_weekdays) BETWEEN 1 AND 7),
  CHECK (operating_weekdays <@ ARRAY[1,2,3,4,5,6,7]::smallint[])
);
-- REVIEW: enforce uniqueness of weekday array values using a validated
-- immutable helper or a normalized weekday relation in a future migration.
-- Likewise, a GiST exclusion constraint for non-overlap requires btree_gist:
-- CREATE EXTENSION IF NOT EXISTS btree_gist;
-- ALTER TABLE public.checklist_schedule_versions ADD CONSTRAINT schedule_versions_no_overlap
-- EXCLUDE USING gist (template_id WITH =,
--   daterange(effective_from, effective_until, '[]') WITH &&);
-- Review inclusive/exclusive boundaries and installed extension first.

-- 2. Explicit machine applicability, with versioned effective periods.
CREATE TABLE public.checklist_schedule_machines (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  schedule_version_id uuid NOT NULL REFERENCES public.checklist_schedule_versions(id) ON DELETE RESTRICT,
  machine_id uuid NOT NULL REFERENCES public.machines(id) ON DELETE RESTRICT,
  effective_from date NOT NULL,
  effective_until date,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (schedule_version_id, machine_id, effective_from),
  UNIQUE (id, schedule_version_id, machine_id),
  CHECK (effective_until IS NULL OR effective_until >= effective_from)
);
-- REVIEW: prevent overlapping applicability periods for the same version/machine.

-- 3. Work-centre shift definitions and optional machine-specific shifts.
CREATE TABLE public.checklist_operating_shifts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  work_centre_id uuid NOT NULL REFERENCES public.work_centres(id) ON DELETE RESTRICT,
  machine_id uuid REFERENCES public.machines(id) ON DELETE RESTRICT,
  name text NOT NULL CHECK (length(btrim(name)) > 0),
  start_local_time time NOT NULL,
  end_local_time time NOT NULL,
  weekdays smallint[] NOT NULL DEFAULT ARRAY[1,2,3,4,5]::smallint[],
  effective_from date NOT NULL,
  effective_until date,
  active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (start_local_time <> end_local_time),
  CHECK (effective_until IS NULL OR effective_until >= effective_from),
  CHECK (cardinality(weekdays) BETWEEN 1 AND 7),
  CHECK (weekdays <@ ARRAY[1,2,3,4,5,6,7]::smallint[])
);
CREATE TABLE public.checklist_schedule_shifts (
  schedule_version_id uuid NOT NULL REFERENCES public.checklist_schedule_versions(id) ON DELETE RESTRICT,
  shift_id uuid NOT NULL REFERENCES public.checklist_operating_shifts(id) ON DELETE RESTRICT,
  PRIMARY KEY (schedule_version_id, shift_id)
);
-- REVIEW: work-centre/machine consistency and shift override precedence need
-- enforcement; no implicit every-shift obligation without explicit shift link.

-- 4. Authoritative required-check ledger. Count obligations, not runs.
CREATE TABLE public.checklist_obligations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  schedule_version_id uuid NOT NULL,
  template_id uuid NOT NULL,
  schedule_machine_id uuid NOT NULL,
  machine_id uuid NOT NULL,
  shift_id uuid REFERENCES public.checklist_operating_shifts(id) ON DELETE RESTRICT,
  occurrence_key text NOT NULL CHECK (length(btrim(occurrence_key)) > 0),
  nominal_date date NOT NULL,
  due_at timestamptz NOT NULL,
  frequency text NOT NULL CHECK (frequency IN
    ('every_shift','daily','weekly','monthly','quarterly','biannual','annual')),
  inspection_class text NOT NULL CHECK (inspection_class IN ('routine','safety_critical','statutory')),
  status text NOT NULL DEFAULT 'outstanding' CHECK (status IN
    ('outstanding','completed_on_time','completed_late','excluded','resolved')),
  completed_at timestamptz,
  completed_run_id uuid REFERENCES public.checklist_runs(id) ON DELETE SET NULL,
  decision_reason text,
  decided_by uuid REFERENCES public.users(id) ON DELETE SET NULL,
  decided_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY (schedule_version_id, template_id)
    REFERENCES public.checklist_schedule_versions(id, template_id) ON DELETE RESTRICT,
  FOREIGN KEY (schedule_machine_id, schedule_version_id, machine_id)
    REFERENCES public.checklist_schedule_machines(id, schedule_version_id, machine_id) ON DELETE RESTRICT,
  UNIQUE (schedule_version_id, machine_id, occurrence_key),
  CHECK (status NOT IN ('completed_on_time','completed_late') OR completed_at IS NOT NULL),
  CHECK (status NOT IN ('excluded','resolved') OR
    (decided_at IS NOT NULL AND decided_by IS NOT NULL AND length(btrim(coalesce(decision_reason,''))) > 0)),
  CHECK (status <> 'excluded' OR inspection_class = 'routine')
);
CREATE INDEX idx_checklist_obligations_due ON public.checklist_obligations(due_at, status);
CREATE INDEX idx_checklist_obligations_machine_due ON public.checklist_obligations(machine_id, due_at);
CREATE INDEX idx_checklist_obligations_template_due ON public.checklist_obligations(template_id, due_at);
-- REVIEW: cross-table consistency for shift assignment, effective dates, and
-- status/completed_at classification requires trusted transaction logic.

-- 5. Downtime approvals and append-only audit events.
CREATE TABLE public.checklist_equipment_downtime (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  machine_id uuid NOT NULL REFERENCES public.machines(id) ON DELETE RESTRICT,
  starts_at timestamptz NOT NULL,
  ends_at timestamptz,
  reason text NOT NULL CHECK (length(btrim(reason)) > 0),
  approval_status text NOT NULL DEFAULT 'pending' CHECK (approval_status IN ('pending','approved','rejected')),
  recorded_by uuid REFERENCES public.users(id) ON DELETE SET NULL,
  approved_by uuid REFERENCES public.users(id) ON DELETE SET NULL,
  approved_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (ends_at IS NULL OR ends_at > starts_at),
  CHECK (approval_status <> 'approved' OR (approved_by IS NOT NULL AND approved_at IS NOT NULL))
);
CREATE TABLE public.checklist_obligation_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  obligation_id uuid NOT NULL REFERENCES public.checklist_obligations(id) ON DELETE RESTRICT,
  action text NOT NULL CHECK (action IN ('excluded','resolved','reopened','completion_linked')),
  reason text NOT NULL CHECK (length(btrim(reason)) > 0),
  actor_id uuid NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT,
  recorded_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX idx_checklist_obligation_events_history
  ON public.checklist_obligation_events(obligation_id, recorded_at);
-- REVIEW: append-only needs explicit UPDATE/DELETE denial, including trusted
-- service paths; actor and approval must derive from authenticated identity.

-- 6. Nullable links preserve existing runs and assignments.
ALTER TABLE public.checklist_runs ADD COLUMN obligation_id uuid
  REFERENCES public.checklist_obligations(id) ON DELETE SET NULL;
CREATE INDEX idx_checklist_runs_obligation ON public.checklist_runs(obligation_id)
  WHERE obligation_id IS NOT NULL;
-- Production inspection previously identified checklist_assignments. Confirm
-- again before executing a separate, reviewed ALTER TABLE for that table.
-- ALTER TABLE public.checklist_assignments ADD COLUMN obligation_id uuid
--   REFERENCES public.checklist_obligations(id) ON DELETE SET NULL;

-- 7. Security: fail-closed design until policies and grants are reviewed.
ALTER TABLE public.checklist_schedule_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.checklist_schedule_machines ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.checklist_operating_shifts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.checklist_schedule_shifts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.checklist_obligations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.checklist_equipment_downtime ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.checklist_obligation_events ENABLE ROW LEVEL SECURITY;
-- NO GRANTS OR POLICIES ARE APPLIED IN THIS REVIEW DRAFT.
-- Production-ready migration requires explicit SELECT/INSERT/UPDATE/DELETE
-- grants, RLS policies, verified role lookup (existing get_user_role helper),
-- and trusted server-side transaction operations for generation, completion,
-- exclusions and audit. Never allow arbitrary client updates to obligation status.
-- SECURITY DESIGN - REVIEW ONLY
-- Admin and supervisor: manage schedules and machine applicability.
-- Admin and supervisor: approve downtime and exclusions.
-- Quality and maintenance: read compliance information.
-- Operators: complete assigned checklists through authorised workflows.
-- Trusted server process: generate obligations and link completions.
-- No direct client updates to obligation status or completion history.
-- Audit all exclusions, resolutions and completion corrections.
-- Validate RLS policies and SQL grants in an isolated database.
ROLLBACK; -- Mandatory review guard; DO NOT EXECUTE this draft.
