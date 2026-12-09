-- ISOLATED SUPABASE LOCAL ONLY. DO NOT EXECUTE IN PRODUCTION.
-- Prerequisites: compliance-baseline-test-only.sql, compliance-test-schema.sql.
-- All function definitions, test data and policies are rolled back.
BEGIN;

-- Synthetic identity mapping, not a replacement for production users/get_user_role.
CREATE TABLE public.compliance_rpc_test_identities (
  user_id uuid PRIMARY KEY,
  role_name text NOT NULL CHECK(role_name IN ('operator','supervisor','admin'))
);
REVOKE ALL ON public.compliance_rpc_test_identities FROM PUBLIC,anon,authenticated;

-- Synthetic run ownership and explicit association: never infer an obligation
-- by selecting the first outstanding row for a machine/template.
CREATE TABLE public.compliance_rpc_test_run_links (
  run_id uuid PRIMARY KEY,
  owner_id uuid NOT NULL,
  obligation_id uuid UNIQUE
);
REVOKE ALL ON public.compliance_rpc_test_run_links FROM PUBLIC,anon,authenticated;

-- Only this named function can be executed by authenticated callers in the test.
CREATE FUNCTION public.complete_checklist_run_with_compliance_test(
  p_run_id uuid,
  p_status text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $fn$
DECLARE
  v_actor uuid := (SELECT auth.uid());
  v_role text;
  v_run public.checklist_runs%ROWTYPE;
  v_obligation public.compliance_obligations%ROWTYPE;
  v_link public.compliance_rpc_test_run_links%ROWTYPE;
  v_now timestamptz;
BEGIN
  IF v_actor IS NULL THEN RAISE EXCEPTION 'Not authenticated' USING ERRCODE='28000'; END IF;
  SELECT role_name INTO v_role FROM public.compliance_rpc_test_identities WHERE user_id=v_actor;
  IF v_role IS NULL THEN RAISE EXCEPTION 'Unknown user' USING ERRCODE='42501'; END IF;
  IF p_status NOT IN ('completed','aborted') OR p_status IS NULL THEN
    RAISE EXCEPTION 'Invalid terminal status' USING ERRCODE='22023';
  END IF;
  -- Lock run first, then obligation. The simplified fixture has no run status,
  -- user_id or obligation_id columns, so ownership is simulated via mapping below.
  SELECT * INTO v_run FROM public.checklist_runs WHERE id=p_run_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Run not found' USING ERRCODE='42501'; END IF;
  SELECT * INTO v_link FROM public.compliance_rpc_test_run_links
    WHERE run_id=p_run_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Run ownership not configured' USING ERRCODE='42501'; END IF;
  IF v_role='operator' AND v_actor<>v_link.owner_id THEN
    RAISE EXCEPTION 'Forbidden' USING ERRCODE='42501';
  END IF;
  IF v_run.completed_at IS NOT NULL THEN
    RAISE EXCEPTION 'Run already completed' USING ERRCODE='23514';
  END IF;
  -- Explicit synthetic run-to-obligation association; production uses
  -- checklist_runs.obligation_id populated by trusted start-time scheduling.
  SELECT * INTO v_obligation FROM public.compliance_obligations
    WHERE id=v_link.obligation_id FOR UPDATE;
  IF NOT FOUND THEN
    -- Unscheduled runs remain completable in the actual production workflow.
    -- Fixture has no status column, so abort is not persisted here.
    IF p_status='completed' THEN
      UPDATE public.checklist_runs SET completed_at=clock_timestamp() WHERE id=p_run_id;
    END IF;
    RETURN jsonb_build_object('run',jsonb_build_object('id',p_run_id,'status',p_status), 'unscheduled',true);
  END IF;
  IF v_obligation.template_id<>v_run.template_id OR v_obligation.machine_id<>v_run.machine_id THEN
    RAISE EXCEPTION 'Run and obligation mismatch';
  END IF;
  IF v_obligation.status<>'outstanding' THEN RAISE EXCEPTION 'Obligation not outstanding'; END IF;
  IF p_status='aborted' THEN
    -- Abort never completes the obligation. Fixture cannot persist run status.
    RETURN jsonb_build_object('run',jsonb_build_object('id',p_run_id,'status','aborted'), 'unscheduled',false);
  END IF;
  v_now:=clock_timestamp();
  UPDATE public.checklist_runs SET completed_at=v_now WHERE id=p_run_id;
  UPDATE public.compliance_obligations
    SET completed_run_id=p_run_id,completed_at=v_now,
      status=CASE WHEN v_now<=due_at THEN 'completed_on_time' ELSE 'completed_late' END
    WHERE id=v_obligation.id;
  RETURN jsonb_build_object('run',jsonb_build_object('id',p_run_id,'status','completed','completed_at',v_now),
    'obligation_id',v_obligation.id);
END;
$fn$;
REVOKE ALL ON FUNCTION public.complete_checklist_run_with_compliance_test(uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.complete_checklist_run_with_compliance_test(uuid,text) TO authenticated;

INSERT INTO public.compliance_rpc_test_identities(user_id,role_name) VALUES
 ('a1000000-0000-4000-8000-000000000001','operator'),
 ('a1000000-0000-4000-8000-000000000002','operator'),
 ('a1000000-0000-4000-8000-000000000003','supervisor');
INSERT INTO public.machines(id,name) VALUES('a2000000-0000-4000-8000-000000000001','Synthetic Press');
INSERT INTO public.checklist_templates(id,name,type,status,json_definition) VALUES
 ('a3000000-0000-4000-8000-000000000001','Synthetic Check','safety','active','{}');
INSERT INTO public.compliance_schedule_versions(id,template_id,version,frequency,anchor_date,due_local_time,effective_from) VALUES
 ('a4000000-0000-4000-8000-000000000001','a3000000-0000-4000-8000-000000000001',1,'daily','2026-12-01','16:00','2026-12-01');
INSERT INTO public.compliance_schedule_machines(id,schedule_version_id,machine_id,effective_from) VALUES
 ('a5000000-0000-4000-8000-000000000001','a4000000-0000-4000-8000-000000000001','a2000000-0000-4000-8000-000000000001','2026-12-01');
INSERT INTO public.compliance_obligations(id,schedule_version_id,template_id,schedule_machine_id,machine_id,occurrence_key,nominal_date,due_at) VALUES
 ('a6000000-0000-4000-8000-000000000001','a4000000-0000-4000-8000-000000000001','a3000000-0000-4000-8000-000000000001','a5000000-0000-4000-8000-000000000001','a2000000-0000-4000-8000-000000000001','2026-12-01','2026-12-01','2026-12-01 16:00+00');
INSERT INTO public.checklist_runs(id,template_id,machine_id) VALUES
 ('a7000000-0000-4000-8000-000000000001','a3000000-0000-4000-8000-000000000001','a2000000-0000-4000-8000-000000000001');
INSERT INTO public.compliance_rpc_test_run_links(run_id,owner_id,obligation_id) VALUES
 ('a7000000-0000-4000-8000-000000000001','a1000000-0000-4000-8000-000000000001','a6000000-0000-4000-8000-000000000001');

-- Simulate an authenticated JWT claim and the database role; not a signed JWT test.
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000002',true);
DO $$ DECLARE rejected boolean:=false; BEGIN
  BEGIN PERFORM public.complete_checklist_run_with_compliance_test('a7000000-0000-4000-8000-000000000001','completed');
  EXCEPTION WHEN insufficient_privilege THEN rejected:=true; END;
  IF NOT rejected THEN RAISE EXCEPTION 'Other operator unexpectedly authorised'; END IF;
END $$;
SELECT set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000001',true);
DO $$ DECLARE result jsonb; BEGIN
  result:=public.complete_checklist_run_with_compliance_test('a7000000-0000-4000-8000-000000000001','completed');
  IF result->'run'->>'status'<>'completed' THEN RAISE EXCEPTION 'Completion failed'; END IF;
END $$;
RESET ROLE;
DO $$ BEGIN
  IF (SELECT status FROM public.compliance_obligations WHERE id='a6000000-0000-4000-8000-000000000001') <> 'completed_late' THEN
    RAISE EXCEPTION 'Obligation was not completed late'; END IF;
  IF (SELECT completed_at FROM public.checklist_runs WHERE id='a7000000-0000-4000-8000-000000000001') IS NULL THEN
    RAISE EXCEPTION 'Run was not updated'; END IF;
  IF has_function_privilege('anon','public.complete_checklist_run_with_compliance_test(uuid,text)','EXECUTE') THEN
    RAISE EXCEPTION 'Anonymous execute grant exists'; END IF;
  RAISE NOTICE 'PASS: restricted prototype RPC denies other operator, updates run and obligation, blocks anon execute';
END $$;
ROLLBACK;
