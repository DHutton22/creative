-- COMPLIANCE RELEASE CANDIDATE / NOT YET APPROVED FOR PRODUCTION EXECUTION
-- Assumes existing compliance_* tables, configured schedules, checklist_runs.obligation_id.
-- Run only after verifying on an isolated copy of the actual production schema.
-- Deliberately does NOT grant client write access to compliance tables.
BEGIN;

-- Authoritative occurrence generator: daily weekday obligations and one initial
-- weekly previous-completion obligation. Call explicitly via trusted scheduler.
-- Dates are London local; future generator calls must be idempotent.
CREATE OR REPLACE FUNCTION public.generate_compliance_obligations(p_from date,p_through date)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $fn$
DECLARE v_count integer:=0; v_schedule record; v_day date; v_key text; v_due timestamptz;
BEGIN
 IF (SELECT auth.role()) IS DISTINCT FROM 'service_role' THEN
   RAISE EXCEPTION 'Service role only' USING ERRCODE='42501'; END IF;
 IF p_from IS NULL OR p_through IS NULL OR p_through<p_from OR p_through-p_from>31 THEN
   RAISE EXCEPTION 'Invalid generation window'; END IF;
 FOR v_schedule IN
   SELECT sv.id AS schedule_id,sv.template_id,sv.frequency,sv.schedule_mode,
          sv.anchor_date,sv.due_local_time,sv.operating_weekdays,
          sv.effective_from,sv.effective_until,
          sm.id AS assignment_id,sm.machine_id,
          sm.effective_from AS machine_from,sm.effective_until AS machine_until
   FROM public.compliance_schedule_versions sv
   JOIN public.compliance_schedule_machines sm ON sm.schedule_version_id=sv.id
 LOOP
   IF v_schedule.schedule_mode='previous_completion' THEN
     -- Initial weekly occurrence only; subsequent occurrences are created
     -- transactionally after completion by the completion RPC below.
     v_day:=v_schedule.anchor_date;
     IF v_day BETWEEN p_from AND p_through AND v_day>=v_schedule.effective_from
        AND (v_schedule.effective_until IS NULL OR v_day<=v_schedule.effective_until)
        AND v_day>=v_schedule.machine_from
        AND (v_schedule.machine_until IS NULL OR v_day<=v_schedule.machine_until) THEN
       v_due:=(v_day::timestamp+v_schedule.due_local_time) AT TIME ZONE 'Europe/London';
       v_key:=v_schedule.schedule_id::text||':'||v_schedule.machine_id::text||':'||v_day::text;
       INSERT INTO public.compliance_obligations(schedule_version_id,template_id,schedule_machine_id,machine_id,occurrence_key,nominal_date,due_at)
       VALUES(v_schedule.schedule_id,v_schedule.template_id,v_schedule.assignment_id,v_schedule.machine_id,v_key,v_day,v_due)
       ON CONFLICT(schedule_version_id,machine_id,occurrence_key) DO NOTHING;
       GET DIAGNOSTICS v_count=ROW_COUNT;
     END IF;
   ELSIF v_schedule.frequency='daily' AND v_schedule.schedule_mode='fixed_schedule' THEN
     FOR v_day IN SELECT generate_series(p_from,p_through,'1 day'::interval)::date LOOP
       IF extract(isodow from v_day)::integer=ANY(v_schedule.operating_weekdays)
          AND v_day>=v_schedule.anchor_date AND v_day>=v_schedule.effective_from
          AND (v_schedule.effective_until IS NULL OR v_day<=v_schedule.effective_until)
          AND v_day>=v_schedule.machine_from
          AND (v_schedule.machine_until IS NULL OR v_day<=v_schedule.machine_until) THEN
         v_due:=(v_day::timestamp+v_schedule.due_local_time) AT TIME ZONE 'Europe/London';
         v_key:=v_schedule.schedule_id::text||':'||v_schedule.machine_id::text||':'||v_day::text;
         INSERT INTO public.compliance_obligations(schedule_version_id,template_id,schedule_machine_id,machine_id,occurrence_key,nominal_date,due_at)
         VALUES(v_schedule.schedule_id,v_schedule.template_id,v_schedule.assignment_id,v_schedule.machine_id,v_key,v_day,v_due)
         ON CONFLICT(schedule_version_id,machine_id,occurrence_key) DO NOTHING;
         -- Count is advisory; actual reporting queries read the ledger.
       END IF;
     END LOOP;
   END IF;
 END LOOP;
 RETURN (SELECT count(*)::integer FROM public.compliance_obligations
         WHERE nominal_date BETWEEN p_from AND p_through);
END $fn$;
REVOKE ALL ON FUNCTION public.generate_compliance_obligations(date,date) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.generate_compliance_obligations(date,date) TO service_role;

-- Transactional checklist start, called with authenticated user session.
CREATE OR REPLACE FUNCTION public.start_checklist_run_with_compliance(
 p_template_id uuid,p_machine_id uuid,p_job_number text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $fn$
DECLARE v_actor uuid:=auth.uid();v_role text;v_obligation uuid;v_run uuid;
BEGIN
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Not authenticated' USING ERRCODE='42501'; END IF;
 SELECT public.get_user_role(v_actor)::text INTO v_role;
 IF v_role IS NULL THEN RAISE EXCEPTION 'Unknown user' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.checklist_templates WHERE id=p_template_id AND status='active')
    OR NOT EXISTS(SELECT 1 FROM public.machines WHERE id=p_machine_id) THEN
   RAISE EXCEPTION 'Invalid checklist or machine'; END IF;
 -- Serialize starts for the same template/machine, avoiding two runs claiming
 -- one open obligation. Do not auto-create requirements from browser requests.
 PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_template_id::text||':'||p_machine_id::text,0));
 SELECT o.id INTO v_obligation FROM public.compliance_obligations o
 WHERE o.template_id=p_template_id AND o.machine_id=p_machine_id
   AND o.status='outstanding' AND o.nominal_date <= (clock_timestamp() AT TIME ZONE 'Europe/London')::date
   AND NOT EXISTS(SELECT 1 FROM public.checklist_runs r WHERE r.obligation_id=o.id AND r.status IN ('in_progress','completed'))
 ORDER BY o.due_at,o.id LIMIT 1 FOR UPDATE;
 INSERT INTO public.checklist_runs(template_id,machine_id,user_id,status,started_at,job_number,obligation_id)
 VALUES(p_template_id,p_machine_id,v_actor,'in_progress',clock_timestamp(),p_job_number,v_obligation)
 RETURNING id INTO v_run;
 RETURN jsonb_build_object('runId',v_run);
END $fn$;
REVOKE ALL ON FUNCTION public.start_checklist_run_with_compliance(uuid,uuid,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.start_checklist_run_with_compliance(uuid,uuid,text) TO authenticated;

CREATE OR REPLACE FUNCTION public.complete_checklist_run_with_compliance(p_run_id uuid,p_status text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $fn$
DECLARE v_actor uuid:=auth.uid();v_role text;v_run public.checklist_runs%ROWTYPE;
 v_obligation public.compliance_obligations%ROWTYPE;v_now timestamptz;
 v_schedule public.compliance_schedule_versions%ROWTYPE;v_assignment uuid;v_next date;v_key text;
BEGIN
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Not authenticated' USING ERRCODE='42501'; END IF;
 IF p_status NOT IN ('completed','aborted','in_progress') OR p_status IS NULL THEN RAISE EXCEPTION 'Invalid status'; END IF;
 SELECT * INTO v_run FROM public.checklist_runs WHERE id=p_run_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Run not found'; END IF;
 SELECT public.get_user_role(v_actor)::text INTO v_role;
 IF v_run.user_id IS DISTINCT FROM v_actor AND coalesce(v_role,'') NOT IN ('admin','supervisor') THEN
   RAISE EXCEPTION 'Forbidden' USING ERRCODE='42501'; END IF;
 IF v_run.status IN ('completed','aborted') THEN
   IF v_run.status=p_status THEN RETURN jsonb_build_object('run',to_jsonb(v_run)); END IF;
   RAISE EXCEPTION 'Run already terminal';
 END IF;
 IF p_status='in_progress' THEN RETURN jsonb_build_object('run',to_jsonb(v_run)); END IF;
 IF v_run.obligation_id IS NOT NULL THEN
   SELECT * INTO v_obligation FROM public.compliance_obligations WHERE id=v_run.obligation_id FOR UPDATE;
   IF NOT FOUND OR v_obligation.template_id<>v_run.template_id OR v_obligation.machine_id<>v_run.machine_id THEN
     RAISE EXCEPTION 'Obligation mismatch'; END IF;
   IF v_obligation.status<>'outstanding' THEN RAISE EXCEPTION 'Obligation not open'; END IF;
 END IF;
 v_now:=clock_timestamp();
 UPDATE public.checklist_runs SET status=p_status,completed_at=v_now WHERE id=p_run_id RETURNING * INTO v_run;
 IF p_status='completed' AND v_run.obligation_id IS NOT NULL THEN
   UPDATE public.compliance_obligations SET completed_run_id=p_run_id,completed_at=v_now,
    status=CASE WHEN v_now<=due_at THEN 'completed_on_time' ELSE 'completed_late' END,
    updated_at=v_now WHERE id=v_run.obligation_id;
   INSERT INTO public.compliance_obligation_events(obligation_id,action,reason,actor_id)
   VALUES(v_run.obligation_id,'completion_linked','Checklist completed through authenticated RPC',v_actor);
   -- Create next weekly previous-completion occurrence from actual completion,
   -- never from the previous due date. Date boundary is Europe/London.
   SELECT * INTO v_schedule FROM public.compliance_schedule_versions WHERE id=v_obligation.schedule_version_id;
   IF v_schedule.schedule_mode='previous_completion' AND v_schedule.frequency='weekly' THEN
     v_next:=(v_now AT TIME ZONE 'Europe/London')::date+7;
     SELECT id INTO v_assignment FROM public.compliance_schedule_machines
      WHERE id=v_obligation.schedule_machine_id AND effective_from<=v_next
        AND (effective_until IS NULL OR effective_until>=v_next);
     IF v_assignment IS NOT NULL AND v_next>=v_schedule.effective_from
        AND (v_schedule.effective_until IS NULL OR v_next<=v_schedule.effective_until) THEN
       v_key:=v_schedule.id::text||':'||v_run.machine_id::text||':'||v_next::text;
       INSERT INTO public.compliance_obligations(schedule_version_id,template_id,schedule_machine_id,machine_id,occurrence_key,nominal_date,due_at)
       VALUES(v_schedule.id,v_run.template_id,v_assignment,v_run.machine_id,v_key,v_next,
        (v_next::timestamp+(v_now AT TIME ZONE 'Europe/London')::time) AT TIME ZONE 'Europe/London')
       ON CONFLICT(schedule_version_id,machine_id,occurrence_key) DO NOTHING;
     END IF;
   END IF;
 END IF;
 RETURN jsonb_build_object('run',to_jsonb(v_run));
END $fn$;
REVOKE ALL ON FUNCTION public.complete_checklist_run_with_compliance(uuid,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.complete_checklist_run_with_compliance(uuid,text) TO authenticated;
COMMIT;

