-- FUNCTIONAL TRANSACTION TEST: isolated Supabase Local ONLY.
-- Requires the schema-shape baseline, compliance tables, schedule fields,
-- checklist_runs.obligation_id and installed candidate runtime functions.
-- This test deliberately fails if a required operation is not executable.
-- All fixtures and results are rolled back.
BEGIN;

-- Synthetic users are represented through auth.users and public.users.
-- Real signed JWT testing is a separate required security gate.
DO $$
DECLARE
  v_actor uuid := '91000000-0000-4000-8000-000000000001';
  v_template uuid := '92000000-0000-4000-8000-000000000001';
  v_machine uuid := '93000000-0000-4000-8000-000000000001';
  v_schedule uuid := '94000000-0000-4000-8000-000000000001';
  v_assignment uuid := '95000000-0000-4000-8000-000000000001';
  v_obligation uuid := '96000000-0000-4000-8000-000000000001';
  v_run uuid;
  v_result jsonb;
  v_today date := (now() AT TIME ZONE 'Europe/London')::date;
  v_due timestamptz;
BEGIN
  -- Explicitly create only synthetic records. The isolated baseline's public.users
  -- may have additional required columns; test fails rather than inventing defaults.
  INSERT INTO auth.users(id,instance_id,aud,role,email,encrypted_password,created_at,updated_at)
  VALUES(v_actor,'00000000-0000-0000-0000-000000000000','authenticated','authenticated',
         'synthetic-compliance@example.invalid','',now(),now());
INSERT INTO public.users(
    id,
    email,
    name,
    role,
    created_at,
    updated_at
)
VALUES(
    v_actor,
    'synthetic-compliance@example.invalid',
    'Synthetic Compliance Operator',
    'operator',
    now(),
    now()
);
  INSERT INTO public.machines(id,name) VALUES(v_machine,'Synthetic JunAir Test Machine');
  INSERT INTO public.checklist_templates(id,name,type,status,json_definition,machine_id)
  VALUES(v_template,'Synthetic Daily Test','safety','active','{}',v_machine);
  INSERT INTO public.compliance_schedule_versions
    (id,template_id,version,frequency,anchor_date,due_local_time,effective_from,schedule_mode,operating_weekdays)
  VALUES(v_schedule,v_template,1,'daily',v_today,'16:00',v_today,'fixed_schedule',ARRAY[1,2,3,4,5]::smallint[]);
  INSERT INTO public.compliance_schedule_machines(id,schedule_version_id,machine_id,effective_from)
  VALUES(v_assignment,v_schedule,v_machine,v_today);
  v_due := (v_today::timestamp+time '16:00') AT TIME ZONE 'Europe/London';
  INSERT INTO public.compliance_obligations
    (id,schedule_version_id,template_id,schedule_machine_id,machine_id,occurrence_key,nominal_date,due_at)
  VALUES(v_obligation,v_schedule,v_template,v_assignment,v_machine,'synthetic-daily',v_today,v_due);
END $$;

-- Simulate authenticated PostgREST identity; do not claim this is signed JWT testing.
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','91000000-0000-4000-8000-000000000001',true);
SELECT set_config('request.jwt.claim.role','authenticated',true);

DO $$
DECLARE v_start jsonb; v_done jsonb; v_run uuid; v_status text;
BEGIN
  v_start := public.start_checklist_run_with_compliance(
    '92000000-0000-4000-8000-000000000001',
    '93000000-0000-4000-8000-000000000001',NULL);
  v_run := (v_start->>'runId')::uuid;
  IF v_run IS NULL THEN RAISE EXCEPTION 'Start did not return runId'; END IF;
  IF (SELECT obligation_id FROM public.checklist_runs WHERE id=v_run) IS DISTINCT FROM
     '96000000-0000-4000-8000-000000000001'::uuid THEN
    RAISE EXCEPTION 'Start failed to link obligation'; END IF;
  v_done := public.complete_checklist_run_with_compliance(v_run,'completed');
  IF v_done->'run'->>'status'<>'completed' THEN RAISE EXCEPTION 'Completion did not update run'; END IF;
  SELECT status INTO v_status FROM public.compliance_obligations
  WHERE id='96000000-0000-4000-8000-000000000001';
  IF v_status NOT IN ('completed_on_time','completed_late') THEN
    RAISE EXCEPTION 'Completion did not update obligation'; END IF;
  -- Idempotent repeat must not create another completion event.
  PERFORM public.complete_checklist_run_with_compliance(v_run,'completed');
  IF (SELECT count(*) FROM public.compliance_obligation_events
      WHERE obligation_id='96000000-0000-4000-8000-000000000001')<>1 THEN
    RAISE EXCEPTION 'Duplicate completion event'; END IF;
  RAISE NOTICE 'PASS: authenticated start, obligation link, completion, idempotence';
END $$;
RESET ROLE;
ROLLBACK;
