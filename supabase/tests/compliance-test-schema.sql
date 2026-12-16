-- TEST-ONLY, synthetic, isolated PostgreSQL/Supabase Local. NEVER execute in production.
-- Requires existing public.users, machines, work_centres, checklist_templates, checklist_runs.
-- Do not use this file as a production migration.
BEGIN;
CREATE EXTENSION IF NOT EXISTS btree_gist;
CREATE TABLE public.compliance_schedule_versions (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 template_id uuid NOT NULL REFERENCES public.checklist_templates(id) ON DELETE RESTRICT,
 version integer NOT NULL CHECK (version > 0),
 frequency text NOT NULL CHECK (frequency IN ('daily','weekly')),
 schedule_mode text NOT NULL DEFAULT 'fixed_schedule'
   CHECK (schedule_mode IN ('fixed_schedule','previous_completion')),
 anchor_date date NOT NULL,
 due_local_time time NOT NULL,
 operating_weekdays smallint[] NOT NULL DEFAULT ARRAY[1,2,3,4,5]::smallint[],
 effective_from date NOT NULL,
 effective_until date,
 created_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE(template_id,version), UNIQUE(id,template_id),
 CHECK (effective_until IS NULL OR effective_until >= effective_from),
 CHECK (
   (frequency='daily' AND schedule_mode='fixed_schedule')
   OR (frequency='weekly' AND schedule_mode='previous_completion')
 ),
 CHECK (
   cardinality(operating_weekdays)>0
   AND operating_weekdays <@ ARRAY[1,2,3,4,5,6,7]::smallint[]
 ),
 CONSTRAINT compliance_schedule_versions_no_overlap
 EXCLUDE USING gist (template_id WITH =, daterange(effective_from, effective_until, '[]') WITH &&)
);
CREATE TABLE public.compliance_schedule_machines (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 schedule_version_id uuid NOT NULL REFERENCES public.compliance_schedule_versions(id) ON DELETE RESTRICT,
 machine_id uuid NOT NULL REFERENCES public.machines(id) ON DELETE RESTRICT,
 effective_from date NOT NULL,
 effective_until date,
 UNIQUE(id,schedule_version_id,machine_id),
 CHECK (effective_until IS NULL OR effective_until >= effective_from),
 CONSTRAINT compliance_schedule_machines_no_overlap
 EXCLUDE USING gist (schedule_version_id WITH =, machine_id WITH =, daterange(effective_from,effective_until,'[]') WITH &&)
);
CREATE TABLE public.compliance_obligations (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 schedule_version_id uuid NOT NULL,
 template_id uuid NOT NULL,
 schedule_machine_id uuid NOT NULL,
 machine_id uuid NOT NULL,
 occurrence_key text NOT NULL CHECK (length(btrim(occurrence_key)) > 0),
 nominal_date date NOT NULL,
 due_at timestamptz NOT NULL,
 status text NOT NULL DEFAULT 'outstanding' CHECK (status IN ('outstanding','completed_on_time','completed_late','excluded','resolved')),
 completed_at timestamptz,
 completed_run_id uuid REFERENCES public.checklist_runs(id) ON DELETE SET NULL,
 decision_reason text,
 decided_by uuid REFERENCES public.users(id) ON DELETE RESTRICT,
 decided_at timestamptz,
 created_at timestamptz NOT NULL DEFAULT now(),
 FOREIGN KEY(schedule_version_id,template_id) REFERENCES public.compliance_schedule_versions(id,template_id) ON DELETE RESTRICT,
 FOREIGN KEY(schedule_machine_id,schedule_version_id,machine_id) REFERENCES public.compliance_schedule_machines(id,schedule_version_id,machine_id) ON DELETE RESTRICT,
 UNIQUE(schedule_version_id,machine_id,occurrence_key),
 CHECK(status NOT IN ('completed_on_time','completed_late') OR completed_at IS NOT NULL),
 CHECK(status NOT IN ('excluded','resolved') OR (decided_at IS NOT NULL AND decided_by IS NOT NULL AND length(btrim(coalesce(decision_reason,''))) > 0))
);
CREATE INDEX compliance_obligations_due_idx ON public.compliance_obligations(due_at,status);
CREATE INDEX compliance_obligations_machine_idx ON public.compliance_obligations(machine_id,due_at);
-- Fail closed. No browser-side grants or policies in this test schema.
ALTER TABLE public.compliance_schedule_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.compliance_schedule_machines ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.compliance_obligations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.compliance_schedule_versions,public.compliance_schedule_machines,public.compliance_obligations FROM PUBLIC, anon, authenticated;
COMMIT;
