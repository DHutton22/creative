-- ISOLATED TEST FIXTURE ONLY. NOT A PRODUCTION SCHEMA OR FAITHFUL REPLAY.
-- Based on the user-provided original schema.sql required-column subset.
-- Intended only to exercise proposed compliance constraints. Supabase Local
-- provides auth schema and roles; this fixture does not reproduce production RLS.
BEGIN;
CREATE TYPE public.template_type AS ENUM ('pre_run','first_off','shutdown','maintenance','safety','quality');
CREATE TYPE public.template_status AS ENUM ('draft','active','deprecated');
CREATE TABLE public.users (id uuid PRIMARY KEY REFERENCES auth.users(id), name text NOT NULL);
CREATE TABLE public.work_centres (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), name text NOT NULL);
CREATE TABLE public.machines (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), name text NOT NULL, work_centre_id uuid REFERENCES public.work_centres(id));
CREATE TABLE public.checklist_templates (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), name text NOT NULL,
 type public.template_type NOT NULL, status public.template_status NOT NULL DEFAULT 'draft',
 json_definition jsonb NOT NULL
);
CREATE TABLE public.checklist_runs (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), template_id uuid NOT NULL REFERENCES public.checklist_templates(id),
 machine_id uuid NOT NULL REFERENCES public.machines(id), completed_at timestamptz
);
COMMIT;
