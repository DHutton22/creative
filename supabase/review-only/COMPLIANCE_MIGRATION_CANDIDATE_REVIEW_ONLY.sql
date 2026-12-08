-- CREATIVE COMPOSITES: COMPLIANCE MIGRATION CANDIDATE - REVIEW ONLY
-- DO NOT EXECUTE IN PRODUCTION. NOT APPROVED OR RUNTIME-TESTED.
-- Daily/weekly fixed schedules first; no changes to live folders or existing runs/answers.
-- Transaction ends with ROLLBACK as an additional review guard.
BEGIN;
CREATE EXTENSION IF NOT EXISTS btree_gist;

CREATE TABLE public.checklist_schedule_versions (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 template_id uuid NOT NULL REFERENCES public.checklist_templates(id) ON DELETE RESTRICT,
 version integer NOT NULL CHECK (version > 0),
 frequency text NOT NULL CHECK (frequency IN ('daily','weekly')),
 anchor_date date NOT NULL,
 due_local_time time NOT NULL DEFAULT TIME '16:00',
 timezone text NOT NULL DEFAULT 'Europe/London' CHECK(timezone='Europe/London'),
 effective_from date NOT NULL,
 effective_until date,
 created_by uuid REFERENCES public.users(id) ON DELETE SET NULL,
 created_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE(template_id,version), UNIQUE(id,template_id),
 CHECK(effective_until IS NULL OR effective_until >= effective_from),
 CONSTRAINT checklist_schedule_versions_no_overlap EXCLUDE USING gist
  (template_id WITH =, daterange(effective_from,effective_until,'[]') WITH &&)
);
CREATE TABLE public.checklist_schedule_machines (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 schedule_version_id uuid NOT NULL REFERENCES public.checklist_schedule_versions(id) ON DELETE RESTRICT,
 machine_id uuid NOT NULL REFERENCES public.machines(id) ON DELETE RESTRICT,
 effective_from date NOT NULL,
 effective_until date,
 created_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE(id,schedule_version_id,machine_id),
 CHECK(effective_until IS NULL OR effective_until >= effective_from),
 CONSTRAINT checklist_schedule_machines_no_overlap EXCLUDE USING gist
  (schedule_version_id WITH =,machine_id WITH =,daterange(effective_from,effective_until,'[]') WITH &&)
);
CREATE TABLE public.checklist_obligations (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 schedule_version_id uuid NOT NULL,
 template_id uuid NOT NULL,
 schedule_machine_id uuid NOT NULL,
 machine_id uuid NOT NULL,
 occurrence_key text NOT NULL CHECK(length(btrim(occurrence_key))>0),
 nominal_date date NOT NULL,
 due_at timestamptz NOT NULL,
 status text NOT NULL DEFAULT 'outstanding' CHECK(status IN
   ('outstanding','completed_on_time','completed_late','excluded','resolved')),
 completed_at timestamptz,
 completed_run_id uuid REFERENCES public.checklist_runs(id) ON DELETE SET NULL,
 decision_reason text,
 decided_by uuid REFERENCES public.users(id) ON DELETE RESTRICT,
 decided_at timestamptz,
 created_at timestamptz NOT NULL DEFAULT now(),
 FOREIGN KEY(schedule_version_id,template_id)
   REFERENCES public.checklist_schedule_versions(id,template_id) ON DELETE RESTRICT,
 FOREIGN KEY(schedule_machine_id,schedule_version_id,machine_id)
   REFERENCES public.checklist_schedule_machines(id,schedule_version_id,machine_id) ON DELETE RESTRICT,
 UNIQUE(schedule_version_id,machine_id,occurrence_key),
 UNIQUE(completed_run_id),
 CHECK(status NOT IN ('completed_on_time','completed_late') OR completed_at IS NOT NULL),
 CHECK(status NOT IN ('excluded','resolved') OR
   (decided_by IS NOT NULL AND decided_at IS NOT NULL AND length(btrim(coalesce(decision_reason,'')))>0))
);
CREATE INDEX idx_checklist_obligations_due ON public.checklist_obligations(due_at,status);
CREATE INDEX idx_checklist_obligations_machine ON public.checklist_obligations(machine_id,due_at);
CREATE TABLE public.checklist_obligation_events (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 obligation_id uuid NOT NULL REFERENCES public.checklist_obligations(id) ON DELETE RESTRICT,
 action text NOT NULL CHECK(action IN ('completion_linked','excluded','resolved','reopened')),
 reason text NOT NULL CHECK(length(btrim(reason))>0),
 actor_id uuid NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT,
 recorded_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX idx_checklist_obligation_events_history ON public.checklist_obligation_events(obligation_id,recorded_at);

-- Nullable additions preserve existing run and assignment rows.
ALTER TABLE public.checklist_runs ADD COLUMN obligation_id uuid
 REFERENCES public.checklist_obligations(id) ON DELETE SET NULL;
ALTER TABLE public.checklist_assignments ADD COLUMN obligation_id uuid
 REFERENCES public.checklist_obligations(id) ON DELETE SET NULL;
CREATE INDEX idx_checklist_runs_obligation_id ON public.checklist_runs(obligation_id) WHERE obligation_id IS NOT NULL;
CREATE INDEX idx_checklist_assignments_obligation_id ON public.checklist_assignments(obligation_id) WHERE obligation_id IS NOT NULL;

-- Security intentionally FAILS CLOSED until verified role policies and trusted
-- transactional server operations are reviewed and tested. No client grants.
ALTER TABLE public.checklist_schedule_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.checklist_schedule_machines ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.checklist_obligations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.checklist_obligation_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.checklist_schedule_versions,public.checklist_schedule_machines,
 public.checklist_obligations,public.checklist_obligation_events FROM PUBLIC,anon,authenticated;

-- BLOCKERS: RLS/grants for authenticated read and admin/supervisor configuration;
-- immutable history enforcement; completion-link transaction and signed session
-- authorization; schedule/applicability date validation; concurrency tests;
-- current triggers, default expressions and production rollback review.
ROLLBACK; -- REVIEW ONLY. DO NOT EXECUTE.
