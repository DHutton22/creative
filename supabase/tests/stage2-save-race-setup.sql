-- Synthetic fixtures for concurrent sessions in the isolated test database.
\set ON_ERROR_STOP on
BEGIN;
INSERT INTO auth.users (id, instance_id, aud, role, email, encrypted_password, created_at, updated_at)
VALUES ('e1000000-0000-4000-8000-000000000001', '00000000-0000-0000-0000-000000000000',
  'authenticated', 'authenticated', 'stage2-race@example.invalid', '', now(), now());
INSERT INTO public.users (id, email, name, role)
VALUES ('e1000000-0000-4000-8000-000000000001', 'stage2-race@example.invalid', 'Race test operator', 'operator');
INSERT INTO public.machines (id, name, status, risk_category)
VALUES ('e2000000-0000-4000-8000-000000000001', 'Race test machine', 'available', 'normal');
INSERT INTO public.checklist_templates
  (id, name, type, status, json_definition, machine_id, version, created_at, updated_at)
VALUES ('e3000000-0000-4000-8000-000000000001', 'Race test checklist', 'safety', 'active',
  '{"sections":[]}', 'e2000000-0000-4000-8000-000000000001', 1, now(), now());
INSERT INTO public.checklist_runs (id, template_id, machine_id, user_id, status, started_at)
VALUES ('e4000000-0000-4000-8000-000000000001', 'e3000000-0000-4000-8000-000000000001',
  'e2000000-0000-4000-8000-000000000001', 'e1000000-0000-4000-8000-000000000001',
  'in_progress', now());
COMMIT;
