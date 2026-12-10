-- CREATIVE COMPOSITES: COORDINATED START, COMPLETION AND OBLIGATION RUNTIME
-- RELEASE CANDIDATE: NOT YET EXECUTED OR APPROVED FOR PRODUCTION.
-- Requires existing compliance_* tables, checklist_runs.obligation_id,
-- public.get_user_role(uuid), and configured JunAir/Plant equipment schedules.
BEGIN;

-- Prevent duplicate active claims for the same scheduled obligation.
CREATE UNIQUE INDEX IF NOT EXISTS compliance_unique_active_claim
ON public.checklist_runs(obligation_id)
WHERE obligation_id IS NOT NULL AND status IN ('in_progress','completed');

-- Idempotent, service-role-only generator; run daily by a trusted scheduler.
CREATE OR REPLACE FUNCTION public.generate_compliance_obligations(p_from date,p_to date)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $fn$
DECLARE s record; d date; n integer; inserted integer:=0;
BEGIN
 IF (SELECT auth.role()) IS DISTINCT FROM 'service_role' THEN
  RAISE EXCEPTION 'Service role only' USING ERRCODE='42501'; END IF;
 IF p_from IS NULL OR p_to IS NULL OR p_to<p_from OR p_to-p_from>31 THEN
  RAISE EXCEPTION 'Invalid generation window' USING ERRCODE='22023'; END IF;
 FOR s IN SELECT v.*,a.id AS assignment_id,a.machine_id,
   a.effective_from AS machine_from,a.effective_until AS machine_until
   FROM public.compliance_schedule_versions v
   JOIN public.compliance_schedule_machines a ON a.schedule_version_id=v.id LOOP
  FOR d IN SELECT g::date FROM pg_catalog.generate_series(p_from,p_to,'1 day'::interval) g LOOP
   IF d<s.anchor_date OR d<s.effective_from OR d<s.machine_from
     OR (s.effective_until IS NOT NULL AND d>s.effective_until)
     OR (s.machine_until IS NOT NULL AND d>s.machine_until) THEN CONTINUE; END IF;
   IF s.frequency='daily' AND s.schedule_mode='fixed_schedule' THEN
    IF NOT (EXTRACT(ISODOW FROM d)::integer=ANY(s.operating_weekdays)) THEN CONTINUE; END IF;
   ELSIF s.frequency='weekly' AND s.schedule_mode='previous_completion' THEN
    IF d<>s.anchor_date THEN CONTINUE; END IF;
   ELSE CONTINUE;
   END IF;
   INSERT INTO public.compliance_obligations
    (schedule_version_id,template_id,schedule_machine_id,machine_id,occurrence_key,nominal_date,due_at)
   VALUES(s.id,s.template_id,s.assignment_id,s.machine_id,
    s.id::text||':'||s.machine_id::text||':'||d::text,d,
    (d::timestamp+s.due_local_time) AT TIME ZONE 'Europe/London')
   ON CONFLICT(schedule_version_id,machine_id,occurrence_key) DO NOTHING;
   GET DIAGNOSTICS n=ROW_COUNT; inserted:=inserted+n;
  END LOOP;
 END LOOP;
 RETURN inserted;
END $fn$;
REVOKE ALL ON FUNCTION public.generate_compliance_obligations(date,date) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.generate_compliance_obligations(date,date) TO service_role;

-- Authenticated start; original checklist_runs INSERT RLS requires auth.uid().
-- We additionally require active template and matching template machine if set.
CREATE OR REPLACE FUNCTION public.start_checklist_run_with_compliance(
 p_template_id uuid,p_machine_id uuid,p_job_number text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $fn$
DECLARE actor_id uuid:=(SELECT auth.uid()); v_claim uuid;v_run uuid;
BEGIN
 IF actor_id IS NULL OR (SELECT auth.role())<>'authenticated' THEN
  RAISE EXCEPTION 'Not authenticated' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.users WHERE id=actor_id) THEN
  RAISE EXCEPTION 'Unknown user' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.checklist_templates t WHERE t.id=p_template_id
   AND t.status='active' AND (t.machine_id IS NULL OR t.machine_id=p_machine_id))
   OR NOT EXISTS(SELECT 1 FROM public.machines WHERE id=p_machine_id) THEN
  RAISE EXCEPTION 'Invalid template or machine' USING ERRCODE='42501'; END IF;
 PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_template_id::text||':'||p_machine_id::text,0));
 SELECT o.id INTO v_claim FROM public.compliance_obligations o
 WHERE o.template_id=p_template_id AND o.machine_id=p_machine_id
   AND o.status='outstanding'
   AND o.nominal_date=(pg_catalog.clock_timestamp() AT TIME ZONE 'Europe/London')::date
   AND NOT EXISTS(SELECT 1 FROM public.checklist_runs r WHERE r.obligation_id=o.id
      AND r.status IN ('in_progress','completed'))
 ORDER BY o.due_at,o.id LIMIT 1 FOR UPDATE;
 INSERT INTO public.checklist_runs(template_id,machine_id,user_id,status,started_at,job_number,obligation_id)
 VALUES(p_template_id,p_machine_id,actor_id,'in_progress',pg_catalog.clock_timestamp(),p_job_number,v_claim)
 RETURNING id INTO v_run;
 RETURN pg_catalog.jsonb_build_object('runId',v_run);
END $fn$;
REVOKE ALL ON FUNCTION public.start_checklist_run_with_compliance(uuid,uuid,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.start_checklist_run_with_compliance(uuid,uuid,text) TO authenticated;

-- Atomic completion with ownership/manager checks and audit record.
CREATE OR REPLACE FUNCTION public.complete_checklist_run_with_compliance(p_run_id uuid,p_status text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $fn$
DECLARE actor_id uuid:=(SELECT auth.uid()); v_role text;
 r public.checklist_runs%ROWTYPE; o public.compliance_obligations%ROWTYPE;
 s public.compliance_schedule_versions%ROWTYPE; finished timestamptz;
 next_date date; next_due timestamptz;
BEGIN
 IF actor_id IS NULL OR (SELECT auth.role())<>'authenticated' THEN
  RAISE EXCEPTION 'Not authenticated' USING ERRCODE='42501'; END IF;
 IF p_status IS NULL OR p_status NOT IN ('completed','aborted','in_progress') THEN
  RAISE EXCEPTION 'Invalid status' USING ERRCODE='22023'; END IF;
 SELECT * INTO r FROM public.checklist_runs WHERE id=p_run_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Run not found' USING ERRCODE='42501'; END IF;
 SELECT public.get_user_role(actor_id)::text INTO v_role;
 IF r.user_id IS DISTINCT FROM actor_id AND coalesce(v_role,'') NOT IN ('admin','supervisor') THEN
  RAISE EXCEPTION 'Forbidden' USING ERRCODE='42501'; END IF;
 IF r.status IN ('completed','aborted') THEN
  IF r.status=p_status THEN RETURN pg_catalog.jsonb_build_object('run',pg_catalog.to_jsonb(r)); END IF;
  RAISE EXCEPTION 'Run already terminal' USING ERRCODE='23514'; END IF;
 IF p_status='in_progress' THEN RETURN pg_catalog.jsonb_build_object('run',pg_catalog.to_jsonb(r)); END IF;
 IF r.obligation_id IS NOT NULL THEN
  SELECT * INTO o FROM public.compliance_obligations WHERE id=r.obligation_id FOR UPDATE;
  IF NOT FOUND OR o.template_id IS DISTINCT FROM r.template_id
    OR o.machine_id IS DISTINCT FROM r.machine_id OR o.status<>'outstanding' THEN
   RAISE EXCEPTION 'Obligation mismatch or closed' USING ERRCODE='23514'; END IF;
 END IF;
 finished:=pg_catalog.clock_timestamp();
 UPDATE public.checklist_runs SET status=p_status,completed_at=finished WHERE id=p_run_id RETURNING * INTO r;
 IF p_status='completed' AND r.obligation_id IS NOT NULL THEN
  UPDATE public.compliance_obligations SET completed_run_id=r.id,completed_at=finished,
   status=CASE WHEN finished<=due_at THEN 'completed_on_time' ELSE 'completed_late' END,
   updated_at=finished WHERE id=r.obligation_id;
  INSERT INTO public.compliance_obligation_events(obligation_id,action,reason,actor_id)
   VALUES(r.obligation_id,'completion_linked','Authenticated checklist completion',actor_id);
  SELECT * INTO s FROM public.compliance_schedule_versions WHERE id=o.schedule_version_id;
  IF s.frequency='weekly' AND s.schedule_mode='previous_completion' THEN
   next_date:=(finished AT TIME ZONE 'Europe/London')::date+7;
   next_due:=(next_date::timestamp+(finished AT TIME ZONE 'Europe/London')::time) AT TIME ZONE 'Europe/London';
   IF next_date>=s.effective_from AND (s.effective_until IS NULL OR next_date<=s.effective_until)
     AND EXISTS(SELECT 1 FROM public.compliance_schedule_machines a
       WHERE a.id=o.schedule_machine_id AND a.effective_from<=next_date
         AND (a.effective_until IS NULL OR a.effective_until>=next_date)) THEN
    INSERT INTO public.compliance_obligations
      (schedule_version_id,template_id,schedule_machine_id,machine_id,occurrence_key,nominal_date,due_at)
    VALUES(s.id,o.template_id,o.schedule_machine_id,o.machine_id,
      s.id::text||':'||o.machine_id::text||':'||next_date::text,next_date,next_due)
    ON CONFLICT(schedule_version_id,machine_id,occurrence_key) DO NOTHING;
   END IF;
  END IF;
 END IF;
 RETURN pg_catalog.jsonb_build_object('run',pg_catalog.to_jsonb(r));
END $fn$;
REVOKE ALL ON FUNCTION public.complete_checklist_run_with_compliance(uuid,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.complete_checklist_run_with_compliance(uuid,text) TO authenticated;
COMMIT;

 
