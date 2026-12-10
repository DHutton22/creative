-- CREATIVE COMPOSITES: AUTHENTICATED START + COMPLETION TRANSACTION CANDIDATE
-- DO NOT RUN IN LIVE SUPABASE BEFORE SIGNED-USER INTEGRATION VALIDATION.
-- Requires existing checklist_runs.obligation_id, compliance_* tables,
-- public.get_user_role(uuid), and deployed enum labels as in Dec 2026 exports.
-- Existing answer-saving API is untouched. This script is transactional.
BEGIN;

-- Prevent two in-progress or completed runs claiming one obligation.
CREATE UNIQUE INDEX IF NOT EXISTS compliance_one_active_run_per_obligation
ON public.checklist_runs(obligation_id)
WHERE obligation_id IS NOT NULL AND status IN ('in_progress','completed');

-- Start RPC: caller is derived exclusively from Supabase Auth.
-- For operator start, permission must match the existing checklist-start RLS.
-- This implementation explicitly enforces the currently observed constraints:
-- provisioned user, active template, machine exists and template.machine_id match.
-- If further competency/assignment restrictions exist, this is NOT sufficient.
CREATE OR REPLACE FUNCTION public.start_checklist_run_with_compliance(
  p_template_id uuid, p_machine_id uuid, p_job_number text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
DECLARE
  v_actor uuid := (SELECT auth.uid());
  v_role text;
  v_run uuid;
  v_claim uuid;
BEGIN
  IF v_actor IS NULL OR (SELECT auth.role()) <> 'authenticated' THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;
  SELECT public.get_user_role(v_actor)::text INTO v_role;
  IF v_role IS NULL OR v_role NOT IN ('operator','supervisor','admin','manager') THEN
    RAISE EXCEPTION 'User role not authorised' USING ERRCODE = '42501';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.users WHERE id=v_actor) THEN
    RAISE EXCEPTION 'User not provisioned' USING ERRCODE='42501';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.checklist_templates t
    WHERE t.id=p_template_id AND t.status='active'
      AND (t.machine_id IS NULL OR t.machine_id=p_machine_id)
  ) OR NOT EXISTS (SELECT 1 FROM public.machines WHERE id=p_machine_id) THEN
    RAISE EXCEPTION 'Template not active or machine not applicable' USING ERRCODE='42501';
  END IF;

  -- Serialize starts for the same template/machine and prevent double claims.
  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_template_id::text || ':' || p_machine_id::text,0));

  -- Do not silently attach a current run to an older missed obligation.
  -- A future policy may support controlled late starts, but not by guessing.
  SELECT o.id INTO v_claim
  FROM public.compliance_obligations o
  WHERE o.template_id=p_template_id AND o.machine_id=p_machine_id
    AND o.status='outstanding'
    AND o.nominal_date=(pg_catalog.clock_timestamp() AT TIME ZONE 'Europe/London')::date
    AND NOT EXISTS (
      SELECT 1 FROM public.checklist_runs r
      WHERE r.obligation_id=o.id AND r.status IN ('in_progress','completed'))
  ORDER BY o.due_at,o.id LIMIT 1 FOR UPDATE;

  INSERT INTO public.checklist_runs(
    template_id,machine_id,user_id,status,started_at,job_number,obligation_id)
  VALUES(p_template_id,p_machine_id,v_actor,'in_progress',pg_catalog.clock_timestamp(),
         p_job_number,v_claim)
  RETURNING id INTO v_run;
  RETURN pg_catalog.jsonb_build_object('runId',v_run);
END;
$function$;

-- Completion RPC: run ownership or explicitly authorised supervisor/admin;
-- run + obligation + event + next weekly occurrence commit or roll back together.
CREATE OR REPLACE FUNCTION public.complete_checklist_run_with_compliance(
  p_run_id uuid,p_status text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
DECLARE
  v_actor uuid := (SELECT auth.uid());
  v_role text;
  v_run public.checklist_runs%ROWTYPE;
  v_obligation public.compliance_obligations%ROWTYPE;
  v_schedule public.compliance_schedule_versions%ROWTYPE;
  v_finished timestamptz;
  v_next_day date;
  v_next_due timestamptz;
BEGIN
  IF v_actor IS NULL OR (SELECT auth.role()) <> 'authenticated' THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501';
  END IF;
  IF p_status IS NULL OR p_status NOT IN ('in_progress','completed','aborted') THEN
    RAISE EXCEPTION 'Invalid run status' USING ERRCODE='22023';
  END IF;
  SELECT * INTO v_run FROM public.checklist_runs WHERE id=p_run_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Run not found' USING ERRCODE='42501'; END IF;
  SELECT public.get_user_role(v_actor)::text INTO v_role;
  IF v_run.user_id IS DISTINCT FROM v_actor
     AND coalesce(v_role,'') NOT IN ('admin','supervisor','manager') THEN
    RAISE EXCEPTION 'Not authorised for run' USING ERRCODE='42501';
  END IF;
  IF v_run.status IN ('completed','aborted') THEN
    IF v_run.status=p_status THEN
      RETURN pg_catalog.jsonb_build_object('run',pg_catalog.to_jsonb(v_run));
    END IF;
    RAISE EXCEPTION 'Run already terminal' USING ERRCODE='23514';
  END IF;
  IF p_status='in_progress' THEN
    RETURN pg_catalog.jsonb_build_object('run',pg_catalog.to_jsonb(v_run));
  END IF;

  IF v_run.obligation_id IS NOT NULL THEN
    SELECT * INTO v_obligation FROM public.compliance_obligations
      WHERE id=v_run.obligation_id FOR UPDATE;
    IF NOT FOUND OR v_obligation.template_id IS DISTINCT FROM v_run.template_id
       OR v_obligation.machine_id IS DISTINCT FROM v_run.machine_id
       OR v_obligation.status <> 'outstanding' THEN
      RAISE EXCEPTION 'Obligation mismatch or already closed' USING ERRCODE='23514';
    END IF;
  END IF;

  v_finished:=pg_catalog.clock_timestamp();
  UPDATE public.checklist_runs SET status=p_status,completed_at=v_finished
    WHERE id=p_run_id RETURNING * INTO v_run;

  IF p_status='completed' AND v_run.obligation_id IS NOT NULL THEN
    UPDATE public.compliance_obligations
      SET completed_run_id=p_run_id,completed_at=v_finished,
        status=CASE WHEN v_finished<=due_at THEN 'completed_on_time'
                    ELSE 'completed_late' END,
        updated_at=v_finished
      WHERE id=v_run.obligation_id;
    INSERT INTO public.compliance_obligation_events(
      obligation_id,action,reason,actor_id)
    VALUES(v_run.obligation_id,'completion_linked',
      'Checklist completed by authenticated transaction',v_actor);

    SELECT * INTO v_schedule FROM public.compliance_schedule_versions
      WHERE id=v_obligation.schedule_version_id;
    IF v_schedule.frequency='weekly' AND v_schedule.schedule_mode='previous_completion' THEN
      -- Seven London calendar days from actual completion; not from old due date.
      v_next_day:=(v_finished AT TIME ZONE 'Europe/London')::date+7;
      v_next_due:=(v_next_day::timestamp
          +(v_finished AT TIME ZONE 'Europe/London')::time) AT TIME ZONE 'Europe/London';
      IF v_next_day>=v_schedule.effective_from
         AND (v_schedule.effective_until IS NULL OR v_next_day<=v_schedule.effective_until)
         AND EXISTS (SELECT 1 FROM public.compliance_schedule_machines a
           WHERE a.id=v_obligation.schedule_machine_id
             AND a.effective_from<=v_next_day
             AND (a.effective_until IS NULL OR a.effective_until>=v_next_day)) THEN
        INSERT INTO public.compliance_obligations(
          schedule_version_id,template_id,schedule_machine_id,machine_id,
          occurrence_key,nominal_date,due_at)
        VALUES(v_schedule.id,v_obligation.template_id,v_obligation.schedule_machine_id,
          v_obligation.machine_id,
          v_schedule.id::text||':'||v_obligation.machine_id::text||':'||v_next_day::text,
          v_next_day,v_next_due)
        ON CONFLICT(schedule_version_id,machine_id,occurrence_key) DO NOTHING;
      END IF;
    END IF;
  END IF;
  RETURN pg_catalog.jsonb_build_object('run',pg_catalog.to_jsonb(v_run));
END;
$function$;

-- Restrict default PUBLIC/anonymous execution. Authenticated access is only
-- suitable AFTER the production assignment/competency policy is verified.
REVOKE ALL ON FUNCTION public.start_checklist_run_with_compliance(uuid,uuid,text)
  FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.complete_checklist_run_with_compliance(uuid,text)
  FROM PUBLIC,anon,authenticated;
-- Deliberately NO GRANT to authenticated in this candidate.
-- Production release must add GRANT EXECUTE only after the policy gate passes.
COMMIT;
