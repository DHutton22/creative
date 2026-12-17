-- Isolated test database only. All fixtures and function replacements roll back.
\set ON_ERROR_STOP on
BEGIN;

-- Recreate the legacy functions from command-center-tables.sql as they were
-- before the fix. The real checklist_activity_trigger is installed by the runner.
CREATE OR REPLACE FUNCTION public.log_activity(
  p_user_id uuid, p_action_type text, p_entity_type text, p_entity_id uuid,
  p_machine_id uuid DEFAULT NULL, p_metadata jsonb DEFAULT '{}'
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER AS $$
DECLARE v_id uuid;
BEGIN
  INSERT INTO activity_log (user_id, action_type, entity_type, entity_id, machine_id, metadata)
  VALUES (p_user_id, p_action_type, p_entity_type, p_entity_id, p_machine_id, p_metadata)
  RETURNING id INTO v_id;
  RETURN v_id;
END;
$$;
ALTER FUNCTION public.log_activity(uuid, text, text, uuid, uuid, jsonb) RESET search_path;

CREATE OR REPLACE FUNCTION public.trigger_log_checklist_activity()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    PERFORM log_activity(NEW.user_id, 'checklist_started', 'checklist_run',
      NEW.id, NEW.machine_id, jsonb_build_object('template_id', NEW.template_id));
  ELSIF TG_OP = 'UPDATE' THEN
    IF OLD.status = 'in_progress' AND NEW.status = 'completed' THEN
      PERFORM log_activity(NEW.user_id, 'checklist_completed', 'checklist_run',
        NEW.id, NEW.machine_id, jsonb_build_object('template_id', NEW.template_id,
          'duration_minutes', EXTRACT(EPOCH FROM (NEW.completed_at - NEW.started_at)) / 60));
    ELSIF OLD.status = 'in_progress' AND NEW.status = 'abandoned' THEN
      PERFORM log_activity(NEW.user_id, 'checklist_abandoned', 'checklist_run',
        NEW.id, NEW.machine_id, jsonb_build_object('template_id', NEW.template_id));
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
ALTER FUNCTION public.trigger_log_checklist_activity() RESET search_path;

INSERT INTO auth.users (id, instance_id, aud, role, email, encrypted_password, created_at, updated_at)
VALUES ('a1000000-0000-4000-8000-000000000001', '00000000-0000-0000-0000-000000000000',
  'authenticated', 'authenticated', 'synthetic-activity@example.invalid', '', now(), now());
INSERT INTO public.users (id, email, name, role, created_at, updated_at)
VALUES ('a1000000-0000-4000-8000-000000000001', 'synthetic-activity@example.invalid',
  'Synthetic Activity Operator', 'operator', now(), now());
INSERT INTO public.machines (id, name, status, risk_category, created_at, updated_at)
VALUES ('a2000000-0000-4000-8000-000000000001', 'Synthetic Activity Machine',
  'available', 'normal', now(), now());
INSERT INTO public.checklist_templates
  (id, name, type, status, json_definition, machine_id, version, created_at, updated_at)
VALUES ('a3000000-0000-4000-8000-000000000001', 'Synthetic Activity Checklist', 'safety',
  'active', '{"sections":[]}', 'a2000000-0000-4000-8000-000000000001', 1, now(), now());
INSERT INTO public.compliance_schedule_versions
  (id, template_id, version, frequency, anchor_date, due_local_time, effective_from)
VALUES ('a4000000-0000-4000-8000-000000000001', 'a3000000-0000-4000-8000-000000000001',
  1, 'daily', current_date, '16:00', current_date);
INSERT INTO public.compliance_schedule_machines (id, schedule_version_id, machine_id, effective_from)
VALUES ('a5000000-0000-4000-8000-000000000001', 'a4000000-0000-4000-8000-000000000001',
  'a2000000-0000-4000-8000-000000000001', current_date);
INSERT INTO public.compliance_obligations
  (id, schedule_version_id, template_id, schedule_machine_id, machine_id,
   occurrence_key, nominal_date, due_at)
VALUES ('a6000000-0000-4000-8000-000000000001', 'a4000000-0000-4000-8000-000000000001',
  'a3000000-0000-4000-8000-000000000001', 'a5000000-0000-4000-8000-000000000001',
  'a2000000-0000-4000-8000-000000000001', 'synthetic-activity', current_date, now() + interval '1 day');

-- A legacy client could start this run before the compliance RPC was called.
SET LOCAL search_path = public, pg_catalog;
INSERT INTO public.checklist_runs (id, template_id, machine_id, user_id, status, started_at, obligation_id)
VALUES ('a7000000-0000-4000-8000-000000000001', 'a3000000-0000-4000-8000-000000000001',
  'a2000000-0000-4000-8000-000000000001', 'a1000000-0000-4000-8000-000000000001',
  'in_progress', now(), 'a6000000-0000-4000-8000-000000000001');
SET LOCAL search_path = '';

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'a1000000-0000-4000-8000-000000000001', true);
SELECT set_config('request.jwt.claim.role', 'authenticated', true);
DO $$
DECLARE rejected boolean := false;
BEGIN
  BEGIN
    PERFORM public.complete_checklist_run_with_compliance('a7000000-0000-4000-8000-000000000001', 'completed');
  EXCEPTION WHEN undefined_function THEN
    IF SQLERRM NOT LIKE '%log_activity%' THEN RAISE; END IF;
    rejected := true;
  END;
  IF NOT rejected THEN RAISE EXCEPTION 'Legacy trigger did not reproduce the missing log_activity failure'; END IF;
END
$$;
RESET ROLE;
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.checklist_runs WHERE id = 'a7000000-0000-4000-8000-000000000001' AND status = 'in_progress')
     OR NOT EXISTS (SELECT 1 FROM public.compliance_obligations WHERE id = 'a6000000-0000-4000-8000-000000000001' AND status = 'outstanding')
     OR EXISTS (SELECT 1 FROM public.activity_log WHERE entity_id = 'a7000000-0000-4000-8000-000000000001' AND action_type = 'checklist_completed') THEN
    RAISE EXCEPTION 'Failed completion did not roll back';
  END IF;
END
$$;

\ir ../hotfix_log_activity_search_path.sql

SET LOCAL ROLE authenticated;
DO $$
DECLARE result jsonb;
BEGIN
  result := public.complete_checklist_run_with_compliance('a7000000-0000-4000-8000-000000000001', 'completed');
  IF result -> 'run' ->> 'status' IS DISTINCT FROM 'completed' THEN
    RAISE EXCEPTION 'Fixed completion did not return a completed run';
  END IF;
  -- The start RPC also uses an empty search_path.
  result := public.start_checklist_run_with_compliance(
    'a3000000-0000-4000-8000-000000000001', 'a2000000-0000-4000-8000-000000000001', NULL);
  IF result ->> 'runId' IS NULL THEN RAISE EXCEPTION 'Fixed start did not return a run'; END IF;
END
$$;
RESET ROLE;
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.checklist_runs WHERE id = 'a7000000-0000-4000-8000-000000000001' AND status = 'completed')
     OR NOT EXISTS (SELECT 1 FROM public.compliance_obligations WHERE id = 'a6000000-0000-4000-8000-000000000001'
       AND status IN ('completed_on_time', 'completed_late') AND completed_run_id = 'a7000000-0000-4000-8000-000000000001')
     OR (SELECT count(*) FROM public.compliance_obligation_events WHERE obligation_id = 'a6000000-0000-4000-8000-000000000001') <> 1
     OR (SELECT count(*) FROM public.activity_log WHERE entity_id = 'a7000000-0000-4000-8000-000000000001'
       AND action_type = 'checklist_completed' AND entity_type = 'checklist_run'
       AND user_id = 'a1000000-0000-4000-8000-000000000001' AND machine_id = 'a2000000-0000-4000-8000-000000000001'
       AND metadata ->> 'template_id' = 'a3000000-0000-4000-8000-000000000001' AND metadata ? 'duration_minutes') <> 1
     OR (SELECT count(*) FROM public.activity_log WHERE user_id = 'a1000000-0000-4000-8000-000000000001'
       AND action_type = 'checklist_started' AND entity_type = 'checklist_run') <> 2 THEN
    RAISE EXCEPTION 'Fixed start/completion did not preserve the run, obligation, event and activity records';
  END IF;
  RAISE NOTICE 'PASS: legacy trigger fails under empty search_path; fixed start and completion log activity';
END
$$;
ROLLBACK;
