-- Supabase Local ONLY. Uses synthetic fixtures and rolls back all test records.
\set ON_ERROR_STOP on
BEGIN;

DO $fixture$
DECLARE
  actor_id uuid := '91000000-0000-4000-8000-000000000001';
  other_actor_id uuid := '91000000-0000-4000-8000-000000000002';
  daily_template_id uuid := '92000000-0000-4000-8000-000000000001';
  weekly_template_id uuid := '92000000-0000-4000-8000-000000000002';
  machine_id uuid := '93000000-0000-4000-8000-000000000001';
  daily_schedule_id uuid := '94000000-0000-4000-8000-000000000001';
  weekly_schedule_id uuid := '94000000-0000-4000-8000-000000000002';
  schedule_machine_id uuid := '95000000-0000-4000-8000-000000000001';
  today date := (pg_catalog.now() AT TIME ZONE 'Europe/London')::date;
BEGIN
  INSERT INTO auth.users (id, instance_id, aud, role, email, encrypted_password, created_at, updated_at)
  VALUES
    (actor_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
     'synthetic-compliance@example.invalid', '', now(), now()),
    (other_actor_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
     'synthetic-other@example.invalid', '', now(), now());
  INSERT INTO public.users (id, email, name, role, created_at, updated_at)
  VALUES
    (actor_id, 'synthetic-compliance@example.invalid', 'Synthetic Compliance Operator', 'operator', now(), now()),
    (other_actor_id, 'synthetic-other@example.invalid', 'Synthetic Other Operator', 'operator', now(), now());
  INSERT INTO public.machines (id, name, status, risk_category, created_at, updated_at)
  VALUES ( '93000000-0000-4000-8000-000000000001', 'Synthetic Test Machine', 'available', 'normal', now(), now() );
  INSERT INTO public.checklist_templates
    (id, name, type, status, json_definition, machine_id, version, created_at, updated_at)
  VALUES
    (daily_template_id, 'Synthetic Daily Test', 'safety', 'active',
     '{"sections":[{"id":"s1","title":"Safety","items":[{"id":"q1","label":"Guard check","type":"yes_no","required":true},{"id":"q2","label":"Photo evidence","type":"text","required":false,"photoRequired":true}]}]}'::jsonb,
     machine_id, 1, now(), now()),
    (weekly_template_id, 'Synthetic Weekly Test', 'safety', 'active',
     '{"sections":[]}'::jsonb, machine_id, 1, now(), now());

  INSERT INTO public.compliance_schedule_versions
    (id, template_id, version, frequency, schedule_mode, anchor_date,
     due_local_time, operating_weekdays, effective_from)
  VALUES
    (daily_schedule_id, daily_template_id, 1, 'daily', 'fixed_schedule', today,
     '16:00', ARRAY[EXTRACT(ISODOW FROM today)::smallint], today),
    (weekly_schedule_id, weekly_template_id, 1, 'weekly', 'previous_completion',
     today - 40, '16:00', ARRAY[1, 2, 3, 4, 5]::smallint[], today - 39);

  INSERT INTO public.compliance_schedule_machines
    (id, schedule_version_id, machine_id, effective_from)
  VALUES
    (schedule_machine_id, daily_schedule_id, machine_id, today),
    ('95000000-0000-4000-8000-000000000002', weekly_schedule_id, machine_id, today - 39);
END
$fixture$;

SET LOCAL ROLE service_role;
SELECT set_config('request.jwt.claim.role', 'service_role', true);
DO $generation$
DECLARE generated integer;
BEGIN
  generated := public.generate_compliance_obligations(
    (pg_catalog.now() AT TIME ZONE 'Europe/London')::date,
    (pg_catalog.now() AT TIME ZONE 'Europe/London')::date
  );
  IF generated <> 2 THEN
    RAISE EXCEPTION 'Expected daily and initial weekly obligations, created %', generated;
  END IF;
  IF public.generate_compliance_obligations(
       (pg_catalog.now() AT TIME ZONE 'Europe/London')::date,
       (pg_catalog.now() AT TIME ZONE 'Europe/London')::date
     ) <> 0 THEN
    RAISE EXCEPTION 'Generation was not idempotent';
  END IF;
END
$generation$;
RESET ROLE;

INSERT INTO public.checklist_templates
  (id, name, type, status, json_definition, machine_id, version, created_at, updated_at)
VALUES (
  '92000000-0000-4000-8000-000000000003', 'Synthetic DST Test', 'safety', 'active',
  '{"sections":[]}'::jsonb, '93000000-0000-4000-8000-000000000001', 1, now(), now()
);
INSERT INTO public.compliance_schedule_versions
  (id, template_id, version, frequency, schedule_mode, anchor_date,
   due_local_time, operating_weekdays, effective_from, effective_until)
VALUES (
  '94000000-0000-4000-8000-000000000003', '92000000-0000-4000-8000-000000000003',
  1, 'daily', 'fixed_schedule', DATE '2026-03-27',
  '16:00', ARRAY[1, 2, 3, 4, 5]::smallint[], DATE '2026-03-27', DATE '2026-03-31'
);
INSERT INTO public.compliance_schedule_machines
  (id, schedule_version_id, machine_id, effective_from, effective_until)
VALUES (
  '95000000-0000-4000-8000-000000000003', '94000000-0000-4000-8000-000000000003',
  '93000000-0000-4000-8000-000000000001', DATE '2026-03-27', DATE '2026-03-31'
);

SET LOCAL ROLE service_role;
SELECT set_config('request.jwt.claim.role', 'service_role', true);
DO $calendar$
DECLARE
  actual_count integer;
  friday_due timestamptz;
  monday_due timestamptz;
BEGIN
  PERFORM public.generate_compliance_obligations(DATE '2026-03-27', DATE '2026-03-31');
  SELECT count(*) INTO actual_count FROM public.compliance_obligations
  WHERE schedule_version_id = '94000000-0000-4000-8000-000000000003';
  IF actual_count <> 3 THEN
    RAISE EXCEPTION 'Expected Friday, Monday and Tuesday only, got %', actual_count;
  END IF;
  SELECT due_at INTO friday_due FROM public.compliance_obligations
  WHERE schedule_version_id = '94000000-0000-4000-8000-000000000003'
    AND nominal_date = DATE '2026-03-27';
  SELECT due_at INTO monday_due FROM public.compliance_obligations
  WHERE schedule_version_id = '94000000-0000-4000-8000-000000000003'
    AND nominal_date = DATE '2026-03-30';
  IF friday_due IS DISTINCT FROM TIMESTAMPTZ '2026-03-27 16:00:00+00'
     OR monday_due IS DISTINCT FROM TIMESTAMPTZ '2026-03-30 15:00:00+00' THEN
    RAISE EXCEPTION 'Daily due times did not follow London daylight saving time';
  END IF;
END
$calendar$;
RESET ROLE;

CREATE FUNCTION pg_temp.inspect_compliance_test(p_run_id uuid)
RETURNS TABLE (
  linked_obligation uuid,
  run_status text,
  obligation_status text,
  completed_run_id uuid,
  event_count bigint,
  run_due_at timestamptz,
  obligation_due_at timestamptz
)
LANGUAGE sql
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT run.obligation_id, run.status::text, obligation.status::text,
         obligation.completed_run_id,
         (SELECT count(*) FROM public.compliance_obligation_events AS event
          WHERE event.obligation_id = obligation.id),
         run.due_date, obligation.due_at
  FROM public.checklist_runs AS run
  LEFT JOIN public.compliance_obligations AS obligation
    ON obligation.id = run.obligation_id
  WHERE run.id = p_run_id;
$function$;

CREATE FUNCTION pg_temp.inspect_next_weekly_occurrence(p_schedule_id uuid)
RETURNS date
LANGUAGE sql SECURITY DEFINER SET search_path = ''
AS $function$
  SELECT min(nominal_date)
  FROM public.compliance_obligations
  WHERE schedule_version_id = p_schedule_id
    AND nominal_date > (pg_catalog.now() AT TIME ZONE 'Europe/London')::date;
$function$;

CREATE FUNCTION pg_temp.shift_weekly_completion_to_yesterday(p_run_id uuid)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE
  today date := (pg_catalog.now() AT TIME ZONE 'Europe/London')::date;
  weekly_schedule uuid := '94000000-0000-4000-8000-000000000002';
BEGIN
  UPDATE public.compliance_obligations
  SET completed_at = ((today - 1)::timestamp + TIME '12:00') AT TIME ZONE 'Europe/London'
  WHERE completed_run_id = p_run_id AND schedule_version_id = weekly_schedule;
  UPDATE public.compliance_obligations
  SET nominal_date = today + 6,
      due_at = ((today + 6)::timestamp + TIME '16:00') AT TIME ZONE 'Europe/London',
      occurrence_key = schedule_version_id::text || ':' || machine_id::text || ':' || (today + 6)::text
  WHERE schedule_version_id = weekly_schedule AND status = 'outstanding';
END
$function$;

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '91000000-0000-4000-8000-000000000002', true);
SELECT set_config('request.jwt.claim.role', 'authenticated', true);
DO $authorization$
DECLARE
  rejected boolean := false;
  run_id uuid;
BEGIN
  run_id := (public.start_checklist_run_with_compliance(
    '92000000-0000-4000-8000-000000000002',
    '93000000-0000-4000-8000-000000000001',
    NULL
  ) ->> 'runId')::uuid;
  IF run_id IS NULL THEN
    RAISE EXCEPTION 'Existing run permissions did not allow an operator to start';
  END IF;
  PERFORM public.complete_checklist_run_with_compliance(run_id, 'aborted');
  PERFORM set_config('request.jwt.claim.sub', '', true);
  BEGIN
    PERFORM public.start_checklist_run_with_compliance(
      '92000000-0000-4000-8000-000000000001',
      '93000000-0000-4000-8000-000000000001',
      NULL
    );
  EXCEPTION WHEN insufficient_privilege THEN
    rejected := true;
  END;
  IF NOT rejected THEN
    RAISE EXCEPTION 'Unauthenticated caller was allowed to start';
  END IF;
END
$authorization$;

SELECT set_config('request.jwt.claim.sub', '91000000-0000-4000-8000-000000000001', true);
DO $test$
DECLARE
  started jsonb;
  completed jsonb;
  run_id uuid;
  linked_obligation uuid;
  run_status text;
  obligation_status text;
  completed_run_id uuid;
  event_count bigint;
  rejected boolean;
  due_at timestamptz;
  run_due_at timestamptz;
  next_occurrence date;
BEGIN
  started := public.start_checklist_run_with_compliance(
    '92000000-0000-4000-8000-000000000001',
    '93000000-0000-4000-8000-000000000001',
    NULL
  );
  run_id := (started ->> 'runId')::uuid;
  IF run_id IS NULL THEN RAISE EXCEPTION 'Start did not return runId'; END IF;

  SELECT inspection.linked_obligation, inspection.run_due_at, inspection.obligation_due_at
  INTO linked_obligation, run_due_at, due_at
  FROM pg_temp.inspect_compliance_test(run_id) AS inspection;
  IF linked_obligation IS NULL THEN RAISE EXCEPTION 'Start did not claim its daily obligation'; END IF;
  IF run_due_at IS DISTINCT FROM due_at THEN
    RAISE EXCEPTION 'Run due date does not match the linked obligation';
  END IF;

  rejected := false;
  BEGIN
    UPDATE public.checklist_runs SET status = 'completed'
    WHERE id = (started ->> 'runId')::uuid;
  EXCEPTION WHEN insufficient_privilege THEN
    rejected := true;
  END;
  IF NOT rejected THEN RAISE EXCEPTION 'Direct update bypassed the compliance transaction'; END IF;

  PERFORM set_config('request.jwt.claim.sub', '91000000-0000-4000-8000-000000000002', true);
  rejected := false;
  BEGIN
    PERFORM public.complete_checklist_run_with_compliance(run_id, 'aborted');
  EXCEPTION WHEN insufficient_privilege THEN
    rejected := true;
  END;
  IF NOT rejected THEN RAISE EXCEPTION 'Another operator could update this run'; END IF;
  PERFORM set_config('request.jwt.claim.sub', '91000000-0000-4000-8000-000000000001', true);

  rejected := false;
  BEGIN
    PERFORM public.complete_checklist_run_with_compliance(run_id, 'completed');
  EXCEPTION WHEN check_violation THEN
    rejected := true;
  END;
  IF NOT rejected THEN RAISE EXCEPTION 'Completion without required answers was accepted'; END IF;
  SELECT inspection.run_status, inspection.obligation_status, inspection.event_count
  INTO run_status, obligation_status, event_count
  FROM pg_temp.inspect_compliance_test(run_id) AS inspection;
  IF run_status IS DISTINCT FROM 'in_progress'
     OR obligation_status IS DISTINCT FROM 'outstanding'
     OR event_count <> 0 THEN
    RAISE EXCEPTION 'Rejected completion changed the run, obligation, or audit trail';
  END IF;

  INSERT INTO public.checklist_answers (run_id, section_id, item_id, value, photo_url)
  VALUES (run_id, 's1', 'q1', 'false'::jsonb, NULL);
  INSERT INTO public.checklist_answers (run_id, section_id, item_id, value, photo_url)
  VALUES (run_id, 's1', 'q2', '"captured"'::jsonb, NULL);
  rejected := false;
  BEGIN
    PERFORM public.complete_checklist_run_with_compliance(run_id, 'completed');
  EXCEPTION WHEN check_violation THEN
    rejected := true;
  END;
  IF NOT rejected THEN RAISE EXCEPTION 'Completion without required photo was accepted'; END IF;

  UPDATE public.checklist_answers
  SET photo_url = 'https://example.invalid/photo.jpg'
  WHERE checklist_answers.run_id = (started ->> 'runId')::uuid AND item_id = 'q2';
  completed := public.complete_checklist_run_with_compliance(run_id, 'completed');
  IF completed -> 'run' ->> 'status' IS DISTINCT FROM 'completed' THEN
    RAISE EXCEPTION 'Completion did not return a completed run';
  END IF;

  SELECT inspection.linked_obligation, inspection.run_status, inspection.obligation_status,
         inspection.completed_run_id, inspection.event_count
  INTO linked_obligation, run_status, obligation_status, completed_run_id, event_count
  FROM pg_temp.inspect_compliance_test(run_id) AS inspection;
  IF run_status IS DISTINCT FROM 'completed'
     OR obligation_status NOT IN ('completed_on_time', 'completed_late')
     OR completed_run_id IS DISTINCT FROM run_id
     OR event_count <> 1 THEN
    RAISE EXCEPTION 'Completion did not update its obligation and audit event';
  END IF;

  rejected := false;
  BEGIN
    UPDATE public.checklist_answers SET value = 'true'::jsonb
    WHERE checklist_answers.run_id = (started ->> 'runId')::uuid AND item_id = 'q1';
  EXCEPTION WHEN check_violation THEN
    rejected := true;
  END;
  IF NOT rejected THEN RAISE EXCEPTION 'Completed compliance answers could be changed'; END IF;

  PERFORM public.complete_checklist_run_with_compliance(run_id, 'completed');
  SELECT inspection.event_count INTO event_count FROM pg_temp.inspect_compliance_test(run_id) AS inspection;
  IF event_count <> 1 THEN RAISE EXCEPTION 'Retry created a duplicate completion event'; END IF;

  started := public.start_checklist_run_with_compliance(
    '92000000-0000-4000-8000-000000000002',
    '93000000-0000-4000-8000-000000000001',
    NULL
  );
  run_id := (started ->> 'runId')::uuid;
  completed := public.complete_checklist_run_with_compliance(run_id, 'completed');
  IF completed -> 'run' ->> 'status' IS DISTINCT FROM 'completed' THEN
    RAISE EXCEPTION 'Weekly checklist did not complete';
  END IF;
  SELECT inspection.obligation_status INTO obligation_status
  FROM pg_temp.inspect_compliance_test(run_id) AS inspection;
  IF obligation_status IS DISTINCT FROM 'completed_late' THEN
    RAISE EXCEPTION 'Overdue weekly completion was not marked late';
  END IF;
  SELECT pg_temp.inspect_next_weekly_occurrence('94000000-0000-4000-8000-000000000002')
  INTO next_occurrence;
  IF next_occurrence IS DISTINCT FROM
     (pg_catalog.now() AT TIME ZONE 'Europe/London')::date + 7 THEN
    RAISE EXCEPTION 'Weekly completion did not create its next occurrence';
  END IF;

  started := public.start_checklist_run_with_compliance(
    '92000000-0000-4000-8000-000000000002',
    '93000000-0000-4000-8000-000000000001',
    NULL
  );
  SELECT inspection.linked_obligation INTO linked_obligation
  FROM pg_temp.inspect_compliance_test((started ->> 'runId')::uuid) AS inspection;
  IF linked_obligation IS NOT NULL THEN
    RAISE EXCEPTION 'A second weekly check on the completion day claimed the next occurrence';
  END IF;
  PERFORM public.complete_checklist_run_with_compliance((started ->> 'runId')::uuid, 'aborted');
  PERFORM pg_temp.shift_weekly_completion_to_yesterday(run_id);

  started := public.start_checklist_run_with_compliance(
    '92000000-0000-4000-8000-000000000002',
    '93000000-0000-4000-8000-000000000001',
    NULL
  );
  SELECT inspection.linked_obligation INTO linked_obligation
  FROM pg_temp.inspect_compliance_test((started ->> 'runId')::uuid) AS inspection;
  IF linked_obligation IS NULL THEN
    RAISE EXCEPTION 'An early weekly check on the following day did not claim the next occurrence';
  END IF;
  RAISE NOTICE 'PASS: generation, authorization, required answers/photos, completion, audit, idempotency, weekly recurrence';
END
$test$;

RESET ROLE;
ROLLBACK;
