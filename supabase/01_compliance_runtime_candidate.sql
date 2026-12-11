-- CREATIVE COMPOSITES | CONSOLIDATED RELEASE CANDIDATE
-- DO NOT EXECUTE IN PRODUCTION UNTIL THE GATES IN docs/RELEASE.md PASS.
-- Requires existing compliance tables, schedules, checklist_runs.obligation_id,
-- and public.get_user_role(uuid). No schema/data migration of old checklists.
BEGIN;

-- Only one active/completed run can claim an obligation.
CREATE UNIQUE INDEX IF NOT EXISTS compliance_one_active_claim
ON public.checklist_runs(obligation_id)
WHERE obligation_id IS NOT NULL AND status IN ('in_progress','completed');

-- Daily generator, service-role only, idempotent. Rolling weekly requirements
-- are generated only on completion, not as a fixed weekly series.
CREATE OR REPLACE FUNCTION public.generate_compliance_obligations(p_from date,p_to date)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $fn$
DECLARE s record; d date; n integer; total integer := 0;
BEGIN
 IF (SELECT auth.role()) IS DISTINCT FROM 'service_role' THEN
   RAISE EXCEPTION 'Service role required' USING ERRCODE='42501'; END IF;
 IF p_from IS NULL OR p_to IS NULL OR p_to<p_from OR p_to-p_from>31 THEN
   RAISE EXCEPTION 'Invalid generation range' USING ERRCODE='22023'; END IF;
 FOR s IN
   SELECT v.*, a.id AS assignment_id,a.machine_id,
     a.effective_from AS machine_from,a.effective_until AS machine_until
   FROM public.compliance_schedule_versions v
   JOIN public.compliance_schedule_machines a ON a.schedule_version_id=v.id
 LOOP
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
     GET DIAGNOSTICS n=ROW_COUNT;
     total:=total+n;
   END LOOP;
 END LOOP;
 RETURN total;
END $fn$;
REVOKE ALL ON FUNCTION public.generate_compliance_obligations(date,date) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.generate_compliance_obligations(date,date) TO service_role;

-- Start function. IMPORTANT: this function must NOT be granted to authenticated
-- users until machine competency and template assignment checks are implemented
-- against the actual production rules. It is installed fail-closed.
CREATE OR REPLACE FUNCTION public.start_checklist_run_with_compliance(
  p_template_id uuid,p_machine_id uuid,p_job_number text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $fn$
DECLARE actor_id uuid:=(SELECT auth.uid()); v_run uuid; v_claim uuid;
BEGIN
 IF actor_id IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.users WHERE id=actor_id) THEN
   RAISE EXCEPTION 'User not provisioned' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.checklist_templates t
   WHERE t.id=p_template_id AND t.status='active'
     AND (t.machine_id IS NULL OR t.machine_id=p_machine_id))
   OR NOT EXISTS(SELECT 1 FROM public.machines WHERE id=p_machine_id) THEN
   RAISE EXCEPTION 'Template or machine invalid' USING ERRCODE='42501'; END IF;
 -- Fail closed until actual production competency/assignment authorization is implemented.
 RAISE EXCEPTION 'Compliance start authorization not yet approved' USING ERRCODE='42501';
 -- Future implementation: lock template/machine, claim one explicitly matched
 -- obligation, insert run in same transaction, return {runId:uuid}.
 RETURN pg_catalog.jsonb_build_object('runId',v_run);
END $fn$;
REVOKE ALL ON FUNCTION public.start_checklist_run_with_compliance(uuid,uuid,text)
  FROM PUBLIC,anon,authenticated;

-- Completion function. Run ownership checked; all operations transactional.
-- Kept fail-closed pending exact run-status and RLS validation.
CREATE OR REPLACE FUNCTION public.complete_checklist_run_with_compliance(
  p_run_id uuid,p_status text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $fn$
DECLARE actor_id uuid:=(SELECT auth.uid()); r public.checklist_runs%ROWTYPE;
BEGIN
 IF actor_id IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 IF p_status NOT IN ('completed','aborted','in_progress') OR p_status IS NULL THEN
   RAISE EXCEPTION 'Invalid status' USING ERRCODE='22023'; END IF;
 SELECT * INTO r FROM public.checklist_runs WHERE id=p_run_id FOR UPDATE;
 IF NOT FOUND OR r.user_id IS DISTINCT FROM actor_id THEN
   RAISE EXCEPTION 'Run not owned by caller' USING ERRCODE='42501'; END IF;
 RAISE EXCEPTION 'Compliance completion transaction not yet approved' USING ERRCODE='42501';
 RETURN pg_catalog.jsonb_build_object('run',pg_catalog.to_jsonb(r));
END $fn$;
REVOKE ALL ON FUNCTION public.complete_checklist_run_with_compliance(uuid,text)
  FROM PUBLIC,anon,authenticated;
COMMIT;
