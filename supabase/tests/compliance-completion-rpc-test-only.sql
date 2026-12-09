-- CREATIVE COMPOSITES / ISOLATED TEST ONLY / NOT A PRODUCTION MIGRATION
-- Run in Supabase Local after compliance-baseline-test-only.sql and compliance-test-schema.sql.
-- Requires the simplified test fixture with checklist_runs(id,template_id,machine_id,completed_at).
-- All fixtures and function definitions are rolled back at the end.
BEGIN;

-- This is a prototype of a single atomic database transaction, NOT an approved
-- production RPC. It does not provide production authorization or role checks.
CREATE FUNCTION pg_temp.complete_checklist_run_test(
  p_run_id uuid,
  p_obligation_id uuid,
  p_status text,
  p_completed_at timestamptz
) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
  v_run record;
  v_obligation record;
BEGIN
  IF p_status NOT IN ('completed','aborted') OR p_status IS NULL THEN
    RAISE EXCEPTION 'Invalid terminal status';
  END IF;
  -- Consistent lock ordering: run first, then obligation.
  SELECT * INTO v_run FROM public.checklist_runs WHERE id = p_run_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Run not found'; END IF;
  SELECT * INTO v_obligation FROM public.compliance_obligations
    WHERE id = p_obligation_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Obligation not found'; END IF;
  IF v_run.template_id IS DISTINCT FROM v_obligation.template_id
     OR v_run.machine_id IS DISTINCT FROM v_obligation.machine_id THEN
    RAISE EXCEPTION 'Run and obligation mismatch';
  END IF;
  IF v_obligation.status IN ('completed_on_time','completed_late')
     AND v_obligation.completed_run_id = p_run_id AND p_status = 'completed' THEN
    RETURN jsonb_build_object('run_id',p_run_id,'obligation_id',p_obligation_id,
      'status',v_obligation.status,'idempotent',true);
  END IF;
  IF v_run.completed_at IS NOT NULL OR v_obligation.status <> 'outstanding' THEN
    RAISE EXCEPTION 'Already terminal or resolved';
  END IF;
  IF p_status = 'aborted' THEN
    -- Test fixture has no run status column: no completion is recorded.
    -- Real production implementation must update run.status='aborted' atomically.
    RETURN jsonb_build_object('run_id',p_run_id,'status','aborted','prototype_only',true);
  END IF;
  IF p_completed_at IS NULL THEN RAISE EXCEPTION 'Completion timestamp required'; END IF;
  IF EXISTS(SELECT 1 FROM public.compliance_obligations WHERE completed_run_id=p_run_id) THEN
    RAISE EXCEPTION 'Run already linked elsewhere';
  END IF;
  UPDATE public.checklist_runs SET completed_at=p_completed_at WHERE id=p_run_id;
  UPDATE public.compliance_obligations
     SET completed_at=p_completed_at,completed_run_id=p_run_id,
       status=CASE WHEN p_completed_at <= due_at THEN 'completed_on_time'
                   ELSE 'completed_late' END
   WHERE id=p_obligation_id;
  RETURN jsonb_build_object('run_id',p_run_id,'obligation_id',p_obligation_id,
    'status',(SELECT status FROM public.compliance_obligations WHERE id=p_obligation_id),
    'idempotent',false);
END $$;

DO $$
DECLARE
  m uuid := 'd1000000-0000-4000-8000-000000000001';
  m_other uuid := 'd1000000-0000-4000-8000-000000000002';
  t uuid := 'd2000000-0000-4000-8000-000000000001';
  s uuid := 'd3000000-0000-4000-8000-000000000001';
  a uuid := 'd4000000-0000-4000-8000-000000000001';
  o_on uuid := 'd5000000-0000-4000-8000-000000000001';
  o_late uuid := 'd5000000-0000-4000-8000-000000000002';
  o_missed uuid := 'd5000000-0000-4000-8000-000000000003';
  r_on uuid := 'd6000000-0000-4000-8000-000000000001';
  r_late uuid := 'd6000000-0000-4000-8000-000000000002';
  r_wrong uuid := 'd6000000-0000-4000-8000-000000000003';
  v jsonb;
  rejected boolean;
BEGIN
  INSERT INTO public.machines(id,name) VALUES(m,'Synthetic Press'),(m_other,'Synthetic CNC');
  INSERT INTO public.checklist_templates(id,name,type,status,json_definition)
    VALUES(t,'Synthetic Daily Safety','safety','active','{}');
  INSERT INTO public.compliance_schedule_versions(id,template_id,version,frequency,anchor_date,due_local_time,effective_from)
    VALUES(s,t,1,'daily','2026-12-01','16:00','2026-12-01');
  INSERT INTO public.compliance_schedule_machines(id,schedule_version_id,machine_id,effective_from)
    VALUES(a,s,m,'2026-12-01');
  INSERT INTO public.compliance_obligations
    (id,schedule_version_id,template_id,schedule_machine_id,machine_id,occurrence_key,nominal_date,due_at)
    VALUES
    (o_on,s,t,a,m,'2026-12-01','2026-12-01','2026-12-01T16:00:00Z'),
    (o_late,s,t,a,m,'2026-12-02','2026-12-02','2026-12-02T16:00:00Z'),
    (o_missed,s,t,a,m,'2026-12-03','2026-12-03','2026-12-03T16:00:00Z');
  INSERT INTO public.checklist_runs(id,template_id,machine_id) VALUES
    (r_on,t,m),(r_late,t,m),(r_wrong,t,m_other);

  v := pg_temp.complete_checklist_run_test(r_on,o_on,'completed','2026-12-01T15:30:00Z');
  IF v->>'status' <> 'completed_on_time' THEN RAISE EXCEPTION 'On-time failed'; END IF;
  v := pg_temp.complete_checklist_run_test(r_late,o_late,'completed','2026-12-02T18:00:00Z');
  IF v->>'status' <> 'completed_late' THEN RAISE EXCEPTION 'Late failed'; END IF;
  v := pg_temp.complete_checklist_run_test(r_late,o_late,'completed','2026-12-02T18:00:00Z');
  IF v->>'idempotent' <> 'true' THEN RAISE EXCEPTION 'Idempotent retry failed'; END IF;
  IF (SELECT completed_at FROM public.checklist_runs WHERE id=r_late) IS NULL THEN
    RAISE EXCEPTION 'Run was not updated'; END IF;
  IF (SELECT status FROM public.compliance_obligations WHERE id=o_missed) <> 'outstanding' THEN
    RAISE EXCEPTION 'Missed check disappeared'; END IF;

  rejected := false;
  BEGIN PERFORM pg_temp.complete_checklist_run_test(r_wrong,o_missed,'completed','2026-12-03T15:00:00Z');
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM = 'Run and obligation mismatch' THEN rejected := true; ELSE RAISE; END IF;
  END;
  IF NOT rejected THEN RAISE EXCEPTION 'Wrong machine was accepted'; END IF;
  IF (SELECT completed_at FROM public.checklist_runs WHERE id=r_wrong) IS NOT NULL THEN
    RAISE EXCEPTION 'Rejected run was partially updated'; END IF;

  rejected := false;
  BEGIN PERFORM pg_temp.complete_checklist_run_test(r_on,o_missed,'completed','2026-12-03T15:00:00Z');
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM = 'Already terminal or resolved' THEN rejected := true; ELSE RAISE; END IF;
  END;
  IF NOT rejected THEN RAISE EXCEPTION 'Run linked to a second obligation'; END IF;

  IF (SELECT count(*) FROM public.compliance_obligations WHERE schedule_version_id=s) <> 3 THEN
    RAISE EXCEPTION 'Required obligation count changed'; END IF;
  RAISE NOTICE 'PASS: atomic run/obligation link, on-time, late, retry, mismatch and missed checks';
END $$;
ROLLBACK;
