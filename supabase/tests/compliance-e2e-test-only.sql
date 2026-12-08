-- CREATIVE COMPOSITES: ISOLATED END-TO-END COMPLIANCE TEST
-- ONLY run in disposable Supabase Local AFTER:
--   compliance-baseline-test-only.sql
--   compliance-test-schema.sql
-- Do not run against production. All synthetic fixtures are rolled back.
-- Tests: scheduled requirement -> durable obligation -> checklist run ->
-- atomic completion link -> on-time/late compliance -> missed check retained.
BEGIN;

-- This function exists ONLY inside the test transaction. It is not a proposed
-- production RPC. It locks the obligation, rejects mismatches, and is idempotent
-- for the same run. Real implementation requires authenticated server authorization.
CREATE FUNCTION pg_temp.complete_test_obligation(p_obligation uuid, p_run uuid)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE
  o record;
  r record;
BEGIN
  SELECT * INTO o FROM public.compliance_obligations WHERE id = p_obligation FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Obligation not found'; END IF;
  SELECT * INTO r FROM public.checklist_runs WHERE id = p_run FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Run not found'; END IF;
  IF r.template_id IS DISTINCT FROM o.template_id OR r.machine_id IS DISTINCT FROM o.machine_id THEN
    RAISE EXCEPTION 'Run and obligation refer to different checklist or machine';
  END IF;
  IF r.completed_at IS NULL THEN RAISE EXCEPTION 'Run is not completed'; END IF;
  IF o.status IN ('completed_on_time','completed_late') AND o.completed_run_id = p_run THEN
    RETURN; -- retry of the same completion is safe
  END IF;
  IF o.status <> 'outstanding' THEN RAISE EXCEPTION 'Obligation already resolved or completed'; END IF;
  IF EXISTS (SELECT 1 FROM public.compliance_obligations WHERE completed_run_id = p_run) THEN
    RAISE EXCEPTION 'Run already linked to another obligation';
  END IF;
  UPDATE public.compliance_obligations
    SET completed_at = r.completed_at, completed_run_id = p_run,
        status = CASE WHEN r.completed_at <= o.due_at
                      THEN 'completed_on_time' ELSE 'completed_late' END
  WHERE id = p_obligation;
END $$;

DO $$
DECLARE
  v_machine uuid := 'b1000000-0000-4000-8000-000000000001';
  v_template uuid := 'b2000000-0000-4000-8000-000000000001';
  v_version uuid := 'b3000000-0000-4000-8000-000000000001';
  v_assignment uuid := 'b4000000-0000-4000-8000-000000000001';
  v_on_time uuid := 'b5000000-0000-4000-8000-000000000001';
  v_late uuid := 'b5000000-0000-4000-8000-000000000002';
  v_missed uuid := 'b5000000-0000-4000-8000-000000000003';
  v_run_ontime uuid := 'b6000000-0000-4000-8000-000000000001';
  v_run_late uuid := 'b6000000-0000-4000-8000-000000000002';
  v_run_wrong uuid := 'b6000000-0000-4000-8000-000000000003';
  v_completed integer;
  v_missed_count integer;
  v_on_time_count integer;
  v_required integer;
BEGIN
  INSERT INTO public.machines(id,name) VALUES (v_machine,'SYNTHETIC Press 1');
  INSERT INTO public.checklist_templates(id,name,type,status,json_definition)
  VALUES(v_template,'SYNTHETIC Daily Press Inspection','safety','active','{}'::jsonb);
  INSERT INTO public.compliance_schedule_versions
    (id,template_id,version,frequency,anchor_date,due_local_time,effective_from)
  VALUES(v_version,v_template,1,'daily','2026-12-01','16:00','2026-12-01');
  INSERT INTO public.compliance_schedule_machines
    (id,schedule_version_id,machine_id,effective_from)
  VALUES(v_assignment,v_version,v_machine,'2026-12-01');

  -- Three requirements, even though only two checklist runs exist.
  INSERT INTO public.compliance_obligations
    (id,schedule_version_id,template_id,schedule_machine_id,machine_id,occurrence_key,nominal_date,due_at)
  VALUES
    (v_on_time,v_version,v_template,v_assignment,v_machine,'2026-12-01','2026-12-01','2026-12-01 16:00+00'),
    (v_late,v_version,v_template,v_assignment,v_machine,'2026-12-02','2026-12-02','2026-12-02 16:00+00'),
    (v_missed,v_version,v_template,v_assignment,v_machine,'2026-12-03','2026-12-03','2026-12-03 16:00+00');

  -- Idempotent generation must not create a duplicate obligation.
  INSERT INTO public.compliance_obligations
    (schedule_version_id,template_id,schedule_machine_id,machine_id,occurrence_key,nominal_date,due_at)
  VALUES (v_version,v_template,v_assignment,v_machine,'2026-12-03','2026-12-03','2026-12-03 16:00+00')
  ON CONFLICT (schedule_version_id,machine_id,occurrence_key) DO NOTHING;
  IF (SELECT count(*) FROM public.compliance_obligations WHERE schedule_version_id=v_version) <> 3 THEN
    RAISE EXCEPTION 'Idempotent obligation generation failed';
  END IF;

  INSERT INTO public.checklist_runs(id,template_id,machine_id,completed_at) VALUES
    (v_run_ontime,v_template,v_machine,'2026-12-01 15:30+00'),
    (v_run_late,v_template,v_machine,'2026-12-02 18:00+00');
  PERFORM pg_temp.complete_test_obligation(v_on_time,v_run_ontime);
  PERFORM pg_temp.complete_test_obligation(v_late,v_run_late);
  PERFORM pg_temp.complete_test_obligation(v_late,v_run_late); -- retry must be safe

  IF (SELECT status FROM public.compliance_obligations WHERE id=v_on_time) <> 'completed_on_time' THEN
    RAISE EXCEPTION 'On-time classification failed';
  END IF;
  IF (SELECT status FROM public.compliance_obligations WHERE id=v_late) <> 'completed_late' THEN
    RAISE EXCEPTION 'Late classification failed';
  END IF;
  IF (SELECT status FROM public.compliance_obligations WHERE id=v_missed) <> 'outstanding' THEN
    RAISE EXCEPTION 'Missed obligation was lost';
  END IF;

  -- A completed run cannot satisfy two different occurrences.
  BEGIN
    PERFORM pg_temp.complete_test_obligation(v_missed,v_run_late);
    RAISE EXCEPTION 'A completed run was linked twice';
  EXCEPTION WHEN raise_exception THEN
    -- The helper's error must be the one thrown, not the assertion above.
    IF SQLERRM <> 'Run already linked to another obligation' THEN RAISE; END IF;
  END;

  -- Wrong-machine runs must be rejected.
  INSERT INTO public.machines(id,name) VALUES ('b1000000-0000-4000-8000-000000000002','SYNTHETIC Press 2');
  INSERT INTO public.checklist_runs(id,template_id,machine_id,completed_at)
  VALUES (v_run_wrong,v_template,'b1000000-0000-4000-8000-000000000002','2026-12-03 15:00+00');
  BEGIN
    PERFORM pg_temp.complete_test_obligation(v_missed,v_run_wrong);
    RAISE EXCEPTION 'Wrong-machine run was accepted';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM <> 'Run and obligation refer to different checklist or machine' THEN RAISE; END IF;
  END;

  SELECT count(*),count(*) FILTER (WHERE status='completed_on_time'),
         count(*) FILTER (WHERE status='completed_late'),
         count(*) FILTER (WHERE status='outstanding')
  INTO v_required,v_on_time_count,v_completed,v_missed_count
  FROM public.compliance_obligations WHERE schedule_version_id=v_version;
  IF v_required<>3 OR v_on_time_count<>1 OR v_completed<>1 OR v_missed_count<>1 THEN
    RAISE EXCEPTION 'Compliance totals incorrect: required %, on-time %, late %, missed %',
      v_required,v_on_time_count,v_completed,v_missed_count;
  END IF;
  RAISE NOTICE 'PASS: 3 required, 1 on-time, 1 late, 1 missed; retry and wrong links rejected';
END $$;
ROLLBACK;
