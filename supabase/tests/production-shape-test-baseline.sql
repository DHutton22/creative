-- ISOLATED SCHEMA-SHAPE FIXTURE GENERATED FROM 2026-12-08 PRODUCTION CATALOG EXPORTS
-- NOT a faithful production clone. DO NOT RUN AGAINST PRODUCTION.
-- Designed for Supabase Local with auth.users already provided.
-- Deliberately excludes production records, function bodies, column default expressions and live RLS policies.
-- Additional dependency stubs below are synthetic and not authoritative.
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgcrypto;

CREATE TYPE public."machine_status" AS ENUM ('available', 'in_use', 'under_maintenance', 'locked_out', 'decommissioned');
CREATE TYPE public."risk_category" AS ENUM ('normal', 'high_risk', 'aerospace');
CREATE TYPE public."run_status" AS ENUM ('in_progress', 'completed', 'aborted', 'blocked_critical');
CREATE TYPE public."shift_type" AS ENUM ('day', 'night', 'mid');
CREATE TYPE public."template_status" AS ENUM ('draft', 'active', 'deprecated');
CREATE TYPE public."template_type" AS ENUM ('pre_run', 'first_off', 'shutdown', 'maintenance', 'safety', 'quality', 'tpm');
CREATE TYPE public."tpm_level" AS ENUM ('L1', 'L2', 'L3');
CREATE TYPE public."user_role" AS ENUM ('admin', 'supervisor', 'operator', 'maintenance', 'quality', 'manager');

-- Synthetic placeholders for referenced tables outside the six-table scope.
CREATE TABLE IF NOT EXISTS public.moulds (id uuid PRIMARY KEY);
CREATE TABLE IF NOT EXISTS public.checklist_folders (id uuid PRIMARY KEY);

CREATE TABLE public."users" (
  "id" uuid NOT NULL,
  "email" text NOT NULL,
  "name" text NOT NULL,
  "role" public."user_role" NOT NULL,
  "department" text,
  "site" text,
  "avatar_url" text,
  "created_at" timestamptz NOT NULL,
  "updated_at" timestamptz NOT NULL,
  "username" varchar
);

CREATE TABLE public."work_centres" (
  "id" uuid NOT NULL,
  "name" text NOT NULL,
  "description" text,
  "display_order" int4,
  "created_at" timestamptz NOT NULL,
  "updated_at" timestamptz NOT NULL
);

CREATE TABLE public."machines" (
  "id" uuid NOT NULL,
  "name" text NOT NULL,
  "manufacturer" text,
  "model" text,
  "serial_number" text,
  "location" text,
  "status" public."machine_status" NOT NULL,
  "risk_category" public."risk_category" NOT NULL,
  "description" text,
  "image_url" text,
  "created_at" timestamptz NOT NULL,
  "updated_at" timestamptz NOT NULL,
  "work_centre_id" uuid
);

CREATE TABLE public."checklist_templates" (
  "id" uuid NOT NULL,
  "name" text NOT NULL,
  "type" public."template_type" NOT NULL,
  "machine_id" uuid,
  "version" int4 NOT NULL,
  "status" public."template_status" NOT NULL,
  "json_definition" jsonb NOT NULL,
  "created_by" uuid,
  "approved_by" uuid,
  "approved_at" timestamptz,
  "created_at" timestamptz NOT NULL,
  "updated_at" timestamptz NOT NULL,
  "tpm_level" public."tpm_level",
  "frequency" text,
  "folder_id" uuid
);

CREATE TABLE public."checklist_runs" (
  "id" uuid NOT NULL,
  "template_id" uuid NOT NULL,
  "machine_id" uuid NOT NULL,
  "user_id" uuid NOT NULL,
  "job_number" text,
  "part_number" text,
  "program_name" text,
  "mould_id" uuid,
  "shift" public."shift_type",
  "status" public."run_status" NOT NULL,
  "started_at" timestamptz NOT NULL,
  "completed_at" timestamptz,
  "signature" text,
  "supervisor_override" bool NOT NULL,
  "supervisor_id" uuid,
  "notes" text,
  "work_centre_id" uuid,
  "tpm_level" public."tpm_level",
  "due_date" timestamptz
);

CREATE TABLE public."checklist_assignments" (
  "id" uuid NOT NULL,
  "checklist_template_id" uuid,
  "machine_id" uuid,
  "assigned_to" uuid,
  "assigned_by" uuid,
  "due_date" timestamptz,
  "status" text,
  "created_at" timestamptz
);

ALTER TABLE public."users" ADD CONSTRAINT "users_email_key" UNIQUE (email);
ALTER TABLE public."users" ADD CONSTRAINT "users_id_fkey" FOREIGN KEY (id) REFERENCES auth.users(id) ON DELETE CASCADE;
ALTER TABLE public."users" ADD CONSTRAINT "users_pkey" PRIMARY KEY (id);
ALTER TABLE public."work_centres" ADD CONSTRAINT "work_centres_name_key" UNIQUE (name);
ALTER TABLE public."work_centres" ADD CONSTRAINT "work_centres_pkey" PRIMARY KEY (id);
ALTER TABLE public."machines" ADD CONSTRAINT "machines_pkey" PRIMARY KEY (id);
ALTER TABLE public."machines" ADD CONSTRAINT "machines_work_centre_id_fkey" FOREIGN KEY (work_centre_id) REFERENCES work_centres(id) ON DELETE SET NULL;
ALTER TABLE public."checklist_templates" ADD CONSTRAINT "checklist_templates_approved_by_fkey" FOREIGN KEY (approved_by) REFERENCES users(id) ON DELETE SET NULL;
ALTER TABLE public."checklist_templates" ADD CONSTRAINT "checklist_templates_created_by_fkey" FOREIGN KEY (created_by) REFERENCES users(id) ON DELETE SET NULL;
ALTER TABLE public."checklist_templates" ADD CONSTRAINT "checklist_templates_folder_id_fkey" FOREIGN KEY (folder_id) REFERENCES checklist_folders(id) ON DELETE RESTRICT;
ALTER TABLE public."checklist_templates" ADD CONSTRAINT "checklist_templates_frequency_check" CHECK ((frequency = ANY (ARRAY['once'::text, 'daily'::text, 'weekly'::text, 'monthly'::text, 'quarterly'::text, 'annually'::text])));
ALTER TABLE public."checklist_templates" ADD CONSTRAINT "checklist_templates_machine_id_fkey" FOREIGN KEY (machine_id) REFERENCES machines(id) ON DELETE SET NULL;
ALTER TABLE public."checklist_templates" ADD CONSTRAINT "checklist_templates_pkey" PRIMARY KEY (id);
ALTER TABLE public."checklist_runs" ADD CONSTRAINT "checklist_runs_machine_id_fkey" FOREIGN KEY (machine_id) REFERENCES machines(id) ON DELETE RESTRICT;
ALTER TABLE public."checklist_runs" ADD CONSTRAINT "checklist_runs_mould_id_fkey" FOREIGN KEY (mould_id) REFERENCES moulds(id) ON DELETE SET NULL;
ALTER TABLE public."checklist_runs" ADD CONSTRAINT "checklist_runs_pkey" PRIMARY KEY (id);
ALTER TABLE public."checklist_runs" ADD CONSTRAINT "checklist_runs_supervisor_id_fkey" FOREIGN KEY (supervisor_id) REFERENCES users(id) ON DELETE SET NULL;
ALTER TABLE public."checklist_runs" ADD CONSTRAINT "checklist_runs_template_id_fkey" FOREIGN KEY (template_id) REFERENCES checklist_templates(id) ON DELETE RESTRICT;
ALTER TABLE public."checklist_runs" ADD CONSTRAINT "checklist_runs_user_id_fkey" FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE RESTRICT;
ALTER TABLE public."checklist_runs" ADD CONSTRAINT "checklist_runs_work_centre_id_fkey" FOREIGN KEY (work_centre_id) REFERENCES work_centres(id) ON DELETE SET NULL;
ALTER TABLE public."checklist_assignments" ADD CONSTRAINT "checklist_assignments_assigned_by_fkey" FOREIGN KEY (assigned_by) REFERENCES users(id);
ALTER TABLE public."checklist_assignments" ADD CONSTRAINT "checklist_assignments_assigned_to_fkey" FOREIGN KEY (assigned_to) REFERENCES users(id);
ALTER TABLE public."checklist_assignments" ADD CONSTRAINT "checklist_assignments_checklist_template_id_fkey" FOREIGN KEY (checklist_template_id) REFERENCES checklist_templates(id);
ALTER TABLE public."checklist_assignments" ADD CONSTRAINT "checklist_assignments_machine_id_fkey" FOREIGN KEY (machine_id) REFERENCES machines(id);
ALTER TABLE public."checklist_assignments" ADD CONSTRAINT "checklist_assignments_pkey" PRIMARY KEY (id);

-- RLS enabled, no application policies/grants imported into this fixture.
-- Actual RLS, triggers, function definitions and grants must be reconciled separately.

ALTER TABLE public."users" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."work_centres" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."machines" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."checklist_templates" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."checklist_runs" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."checklist_assignments" ENABLE ROW LEVEL SECURITY;
COMMIT;
