-- Synthetic PostgreSQL only. Do not run against production.
\set ON_ERROR_STOP on
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN;
CREATE TABLE public.user_work_centres (user_id integer PRIMARY KEY, centre_id integer NOT NULL);
CREATE TABLE public.work_centres (id integer PRIMARY KEY);
CREATE TABLE public.machines (id integer PRIMARY KEY, centre_id integer NOT NULL);
CREATE TABLE public.checklist_templates (id integer PRIMARY KEY, centre_id integer NOT NULL);
CREATE TABLE public.checklist_runs (id integer PRIMARY KEY, centre_id integer NOT NULL);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.user_work_centres TO anon, authenticated, service_role;
GRANT TRUNCATE ON public.user_work_centres TO anon, authenticated, service_role;
GRANT SELECT ON public.work_centres, public.machines, public.checklist_templates, public.checklist_runs TO authenticated;
INSERT INTO public.user_work_centres VALUES (1, 1), (2, 2);
INSERT INTO public.work_centres VALUES (1), (2);
INSERT INTO public.machines VALUES (1, 1), (2, 2);
INSERT INTO public.checklist_templates VALUES (1, 1), (2, 2);
INSERT INTO public.checklist_runs VALUES (1, 1), (2, 2);
