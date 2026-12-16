-- Run only against the isolated database prepared by run-functional-test.sh.
\set ON_ERROR_STOP on
BEGIN;
INSERT INTO auth.users (id, instance_id, aud, role, email, encrypted_password, created_at, updated_at)
VALUES ('81000000-0000-4000-8000-000000000001', '00000000-0000-0000-0000-000000000000',
  'authenticated', 'authenticated', 'stage2-test@example.invalid', '', now(), now());
INSERT INTO public.users (id, email, name, role)
VALUES ('81000000-0000-4000-8000-000000000001', 'stage2-test@example.invalid', 'Stage 2 operator', 'operator');
INSERT INTO public.machines (id, name, status, risk_category)
VALUES ('83000000-0000-4000-8000-000000000001', 'Stage 2 machine', 'available', 'normal');
INSERT INTO public.checklist_templates (id, name, type, status, json_definition, machine_id, version, created_at, updated_at)
VALUES ('82000000-0000-4000-8000-000000000001', 'Stage 2 checklist', 'safety', 'active',
  '{"sections":[{"id":"s","items":[{"id":"q","type":"yes_no","required":true,"critical":true}]}]}',
  '83000000-0000-4000-8000-000000000001', 1, now(), now());
INSERT INTO public.compliance_schedule_versions
  (id, template_id, version, frequency, schedule_mode, anchor_date, due_local_time, operating_weekdays, effective_from)
VALUES ('84000000-0000-4000-8000-000000000001', '82000000-0000-4000-8000-000000000001',
  1, 'daily', 'fixed_schedule', (now() AT TIME ZONE 'Europe/London')::date, '16:00',
  ARRAY[EXTRACT(ISODOW FROM now() AT TIME ZONE 'Europe/London')::smallint],
  (now() AT TIME ZONE 'Europe/London')::date);
INSERT INTO public.compliance_schedule_machines (id, schedule_version_id, machine_id, effective_from)
VALUES ('85000000-0000-4000-8000-000000000001', '84000000-0000-4000-8000-000000000001',
  '83000000-0000-4000-8000-000000000001', (now() AT TIME ZONE 'Europe/London')::date);

UPDATE public.stage2_feature_settings
SET enabled = true, updated_at = now()
WHERE name = 'require_failure_comments';

SET LOCAL ROLE service_role;
SELECT set_config('request.jwt.claim.role', 'service_role', true);
SELECT public.generate_compliance_obligations((now() AT TIME ZONE 'Europe/London')::date, (now() AT TIME ZONE 'Europe/London')::date);
RESET ROLE;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.role', 'authenticated', true);
SELECT set_config('request.jwt.claim.sub', '81000000-0000-4000-8000-000000000001', true);
DO $$
DECLARE
  test_run_id uuid;
  result jsonb;
  details text;
  denied boolean := false;
  saved jsonb;
  first_revision uuid;
BEGIN
  test_run_id := (public.start_checklist_run_with_compliance(
    '82000000-0000-4000-8000-000000000001',
    '83000000-0000-4000-8000-000000000001', NULL) ->> 'runId')::uuid;
  saved := public.stage2_save_checklist_answer(test_run_id, 's', 'q', 'false', '  ',
    'test-photo', NULL, '86000000-0000-4000-8000-000000000001');
  first_revision := (saved ->> 'stage2_revision')::uuid;
  BEGIN
    PERFORM public.complete_checklist_run_with_compliance(test_run_id, 'completed');
  EXCEPTION WHEN check_violation THEN
    GET STACKED DIAGNOSTICS details = PG_EXCEPTION_DETAIL;
    denied := details LIKE 'failure_comment_required:%q%';
  END;
  IF NOT denied THEN RAISE EXCEPTION 'Missing failure comment was not rejected'; END IF;
  saved := public.stage2_save_checklist_answer(test_run_id, 's', 'q', 'false',
    'Guard damaged', 'test-photo', first_revision, '86000000-0000-4000-8000-000000000002');
  BEGIN
    PERFORM public.stage2_save_checklist_answer(test_run_id, 's', 'q', 'true',
      NULL, NULL, first_revision, '86000000-0000-4000-8000-000000000003');
    RAISE EXCEPTION 'Stale answer was accepted';
  EXCEPTION WHEN serialization_failure THEN
    NULL;
  END;
  IF (SELECT count(*) FROM public.checklist_answers WHERE run_id = test_run_id AND item_id = 'q') <> 1
     OR (SELECT comment FROM public.checklist_answers WHERE run_id = test_run_id AND item_id = 'q') <> 'Guard damaged'
     OR (SELECT photo_url FROM public.checklist_answers WHERE run_id = test_run_id AND item_id = 'q') <> 'test-photo' THEN
    RAISE EXCEPTION 'Stale save changed or duplicated the answer';
  END IF;
  result := public.complete_checklist_run_with_compliance(test_run_id, 'completed');
  IF result -> 'run' ->> 'status' <> 'completed'
     OR result -> 'obligation' ->> 'status' NOT IN ('completed_on_time', 'completed_late') THEN
    RAISE EXCEPTION 'Completion failed to update the linked obligation: %', result;
  END IF;
  PERFORM public.complete_checklist_run_with_compliance(test_run_id, 'completed');
  BEGIN
    PERFORM public.stage2_save_checklist_answer(test_run_id, 's', 'q', 'true',
      NULL, NULL, (saved ->> 'stage2_revision')::uuid, '86000000-0000-4000-8000-000000000004');
    RAISE EXCEPTION 'Closed run accepted an answer';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;
  PERFORM set_config('request.jwt.claim.sub', '81000000-0000-4000-8000-000000000099', true);
  BEGIN
    PERFORM public.stage2_save_checklist_answer(test_run_id, 's', 'q', 'true',
      NULL, NULL, (saved ->> 'stage2_revision')::uuid, '86000000-0000-4000-8000-000000000005');
    RAISE EXCEPTION 'Another operator was allowed to save';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
  RAISE NOTICE 'PASS: ordered saves reject stale writes, preserve fields, enforce RLS and respect completion';
END;
$$;
RESET ROLE;
ROLLBACK;
