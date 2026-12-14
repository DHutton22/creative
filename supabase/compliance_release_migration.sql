-- Creative Composites compliance release candidate
-- Target: release/compliance-live. REVIEW AND TEST ON NON-PRODUCTION DATABASE FIRST.
-- Requires existing compliance tables and checklist answer schema.
-- This script is transactional; missing prerequisites abort the entire migration.
BEGIN;
DO $$
BEGIN
 IF to_regclass('public.compliance_obligations') IS NULL OR
    to_regclass('public.compliance_schedule_versions') IS NULL OR
    to_regclass('public.compliance_schedule_machines') IS NULL OR
    to_regclass('public.compliance_obligation_events') IS NULL OR
    to_regclass('public.checklist_answers') IS NULL THEN
   RAISE EXCEPTION 'Required compliance/checklist tables missing';
 END IF;
 IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='checklist_templates' AND column_name='json_definition') THEN
   RAISE EXCEPTION 'checklist_templates.json_definition missing';
 END IF;
 IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='checklist_answers' AND column_name='photo_url') THEN
   RAISE EXCEPTION 'checklist_answers.photo_url missing';
 END IF;
 IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public.compliance_obligations'::regclass AND contype='u' AND pg_get_constraintdef(oid) LIKE '%schedule_version_id%machine_id%occurrence_key%') THEN
   RAISE EXCEPTION 'Expected compliance obligation unique constraint missing';
 END IF;
END $$;
-- This index is intentionally shared with the prior candidate's logical rule.
CREATE UNIQUE INDEX IF NOT EXISTS compliance_release_one_active_claim
ON public.checklist_runs(obligation_id)
WHERE obligation_id IS NOT NULL AND status IN ('in_progress','completed');

CREATE OR REPLACE FUNCTION public.generate_compliance_obligations(p_from date,p_to date)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $fn$
DECLARE s record; d date; n integer; total integer:=0;
BEGIN
 IF (SELECT auth.role()) IS DISTINCT FROM 'service_role' THEN
   RAISE EXCEPTION 'Service role required' USING ERRCODE='42501';
 END IF;
 IF p_from IS NULL OR p_to IS NULL OR p_to<p_from OR p_to-p_from>31 THEN
   RAISE EXCEPTION 'Invalid generation range' USING ERRCODE='22023';
 END IF;
 FOR s IN SELECT v.*,a.id AS assignment_id,a.machine_id,
     a.effective_from AS machine_from,a.effective_until AS machine_until
   FROM public.compliance_schedule_versions v
   JOIN public.compliance_schedule_machines a ON a.schedule_version_id=v.id LOOP
  IF s.frequency <> 'daily' OR s.schedule_mode <> 'fixed_schedule' THEN CONTINUE; END IF;
  FOR d IN SELECT g::date FROM pg_catalog.generate_series(p_from,p_to,'1 day'::interval) g LOOP
   IF d<s.anchor_date OR d<s.effective_from OR d<s.machine_from
     OR (s.effective_until IS NOT NULL AND d>s.effective_until)
     OR (s.machine_until IS NOT NULL AND d>s.machine_until)
     OR NOT (EXTRACT(ISODOW FROM d)::integer=ANY(s.operating_weekdays)) THEN CONTINUE; END IF;
   INSERT INTO public.compliance_obligations
    (schedule_version_id,template_id,schedule_machine_id,machine_id,occurrence_key,nominal_date,due_at)
   VALUES (s.id,s.template_id,s.assignment_id,s.machine_id,
     s.id::text||':'||s.machine_id::text||':'||d::text,d,
     (d::timestamp+s.due_local_time) AT TIME ZONE s.timezone)
   ON CONFLICT (schedule_version_id,machine_id,occurrence_key) DO NOTHING;
   GET DIAGNOSTICS n=ROW_COUNT; total:=total+n;
  END LOOP;
 END LOOP;
 RETURN total;
END $fn$;
REVOKE ALL ON FUNCTION public.generate_compliance_obligations(date,date) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.generate_compliance_obligations(date,date) TO service_role;

-- Bootstrap initial weekly obligations separately; do not regenerate rolling weekly occurrences.
CREATE OR REPLACE FUNCTION public.bootstrap_weekly_compliance_obligations()
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $fn$
DECLARE s record; n integer; total integer:=0;
BEGIN
 IF (SELECT auth.role()) IS DISTINCT FROM 'service_role' THEN
  RAISE EXCEPTION 'Service role required' USING ERRCODE='42501'; END IF;
 FOR s IN SELECT v.*,a.id AS assignment_id,a.machine_id,
   a.effective_from AS machine_from,a.effective_until AS machine_until
  FROM public.compliance_schedule_versions v
  JOIN public.compliance_schedule_machines a ON a.schedule_version_id=v.id
  WHERE v.frequency='weekly' AND v.schedule_mode='previous_completion' LOOP
  IF s.anchor_date<s.effective_from OR s.anchor_date<s.machine_from
   OR (s.effective_until IS NOT NULL AND s.anchor_date>s.effective_until)
   OR (s.machine_until IS NOT NULL AND s.anchor_date>s.machine_until) THEN CONTINUE; END IF;
  INSERT INTO public.compliance_obligations
   (schedule_version_id,template_id,schedule_machine_id,machine_id,occurrence_key,nominal_date,due_at)
  VALUES(s.id,s.template_id,s.assignment_id,s.machine_id,
   s.id::text||':'||s.machine_id::text||':'||s.anchor_date::text,
   s.anchor_date,(s.anchor_date::timestamp+s.due_local_time) AT TIME ZONE s.timezone)
  ON CONFLICT(schedule_version_id,machine_id,occurrence_key) DO NOTHING;
  GET DIAGNOSTICS n=ROW_COUNT;total:=total+n;
 END LOOP;
 RETURN total;
END $fn$;
REVOKE ALL ON FUNCTION public.bootstrap_weekly_compliance_obligations() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bootstrap_weekly_compliance_obligations() TO service_role;

CREATE OR REPLACE FUNCTION public.start_checklist_run_with_compliance(
 p_template_id uuid,p_machine_id uuid,p_job_number text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $fn$
DECLARE actor_id uuid:=(SELECT auth.uid()); v_claim uuid; v_run uuid;
BEGIN
 IF actor_id IS NULL OR (SELECT auth.role()) IS DISTINCT FROM 'authenticated' THEN
  RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.users WHERE id=actor_id) THEN
  RAISE EXCEPTION 'User not provisioned' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.checklist_templates t WHERE t.id=p_template_id
  AND t.status='active' AND (t.machine_id IS NULL OR t.machine_id=p_machine_id))
  OR NOT EXISTS(SELECT 1 FROM public.machines WHERE id=p_machine_id) THEN
  RAISE EXCEPTION 'Invalid template or machine' USING ERRCODE='42501'; END IF;
 -- Fail closed for scheduled templates unless an explicit active machine assignment exists.
 IF EXISTS(SELECT 1 FROM public.compliance_schedule_versions v WHERE v.template_id=p_template_id)
 AND NOT EXISTS(SELECT 1 FROM public.compliance_schedule_versions v
  JOIN public.compliance_schedule_machines a ON a.schedule_version_id=v.id
  WHERE v.template_id=p_template_id AND a.machine_id=p_machine_id
  AND (pg_catalog.clock_timestamp() AT TIME ZONE v.timezone)::date>=v.effective_from
  AND (v.effective_until IS NULL OR (pg_catalog.clock_timestamp() AT TIME ZONE v.timezone)::date<=v.effective_until)
  AND (pg_catalog.clock_timestamp() AT TIME ZONE v.timezone)::date>=a.effective_from
  AND (a.effective_until IS NULL OR (pg_catalog.clock_timestamp() AT TIME ZONE v.timezone)::date<=a.effective_until)) THEN
  RAISE EXCEPTION 'No active compliance assignment for machine' USING ERRCODE='42501'; END IF;
 PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_template_id::text||':'||p_machine_id::text,0));
 SELECT o.id INTO v_claim FROM public.compliance_obligations o
 WHERE o.template_id=p_template_id AND o.machine_id=p_machine_id AND o.status='outstanding'
 AND NOT EXISTS(SELECT 1 FROM public.checklist_runs r WHERE r.obligation_id=o.id
  AND r.status IN ('in_progress','completed'))
 ORDER BY CASE WHEN o.due_at<=pg_catalog.clock_timestamp() THEN 0 ELSE 1 END,
   o.due_at,o.id LIMIT 1 FOR UPDATE;
 -- A scheduled checklist must not silently become an untracked run.
 IF v_claim IS NULL AND EXISTS(SELECT 1 FROM public.compliance_schedule_versions v
  JOIN public.compliance_schedule_machines a ON a.schedule_version_id=v.id
WHERE v.template_id=p_template_id
AND a.machine_id=p_machine_id) THEN
    RAISE EXCEPTION
    'No unclaimed scheduled obligation; ask supervisor to check scheduling'
    USING ERRCODE='23514';
END IF;

INSERT INTO public.checklist_runs (
    id,
    template_id,
    machine_id,
    user_id,
    status,
    started_at,
    job_number,
    obligation_id,
    supervisor_override
)
VALUES (
    gen_random_uuid(),
    p_template_id,
    p_machine_id,
    actor_id,
    'in_progress',
    pg_catalog.clock_timestamp(),
    p_job_number,
    v_claim,
    false
)
RETURNING id INTO v_run;

RETURN pg_catalog.jsonb_build_object('runId', v_run);
END $fn$;

REVOKE ALL ON FUNCTION
public.start_checklist_run_with_compliance(uuid,uuid,text)
FROM PUBLIC,anon;

GRANT EXECUTE ON FUNCTION
public.start_checklist_run_with_compliance(uuid,uuid,text)
TO authenticated;
CREATE OR REPLACE FUNCTION public.complete_checklist_run_with_compliance(p_run_id uuid,p_status text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $fn$
DECLARE actor_id uuid:=(SELECT auth.uid()); v_role text;
 r public.checklist_runs%ROWTYPE; o public.compliance_obligations%ROWTYPE;
 s public.compliance_schedule_versions%ROWTYPE; finished timestamptz;
 next_date date; missing_count integer;
BEGIN
 IF actor_id IS NULL OR (SELECT auth.role()) IS DISTINCT FROM 'authenticated' THEN
  RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 IF p_status IS NULL OR p_status NOT IN ('completed','aborted') THEN
  RAISE EXCEPTION 'Invalid terminal status' USING ERRCODE='22023'; END IF;
 SELECT * INTO r FROM public.checklist_runs WHERE id=p_run_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Run not found' USING ERRCODE='42501'; END IF;
 SELECT public.get_user_role(actor_id)::text INTO v_role;
 IF r.user_id IS DISTINCT FROM actor_id AND coalesce(v_role,'') NOT IN ('admin','supervisor') THEN
  RAISE EXCEPTION 'Forbidden' USING ERRCODE='42501'; END IF;
 IF r.status IN ('completed','aborted') THEN
  IF r.status=p_status THEN RETURN pg_catalog.jsonb_build_object('run',pg_catalog.to_jsonb(r)); END IF;
  RAISE EXCEPTION 'Run already terminal' USING ERRCODE='23514'; END IF;
 IF r.status<>'in_progress' THEN RAISE EXCEPTION 'Unexpected run state' USING ERRCODE='23514'; END IF;
 IF p_status='completed' THEN
  -- Validate every item, including legacy definitions; comment-only answers do not count.
  SELECT count(*) INTO missing_count
  FROM public.checklist_templates t
  CROSS JOIN LATERAL pg_catalog.jsonb_array_elements(coalesce(t.json_definition::jsonb->'sections','[]'::jsonb)) sec
  CROSS JOIN LATERAL pg_catalog.jsonb_array_elements(coalesce(sec->'items','[]'::jsonb)) item
  WHERE t.id=r.template_id AND NOT EXISTS (
   SELECT 1 FROM public.checklist_answers a
   WHERE a.run_id=r.id AND a.item_id::text=item->>'id'
    AND a.value IS NOT NULL AND a.value::text NOT IN ('null','""')
    AND (coalesce((item->>'photoRequired')::boolean,false)=false
         OR nullif(a.photo_url,'') IS NOT NULL));
  IF missing_count>0 THEN
   RAISE EXCEPTION 'Checklist has % unanswered items or missing required photos',missing_count USING ERRCODE='23514';
  END IF;
 END IF;
 IF r.obligation_id IS NOT NULL THEN
  SELECT * INTO o FROM public.compliance_obligations WHERE id=r.obligation_id FOR UPDATE;
  IF NOT FOUND OR o.template_id IS DISTINCT FROM r.template_id OR o.machine_id IS DISTINCT FROM r.machine_id
   OR o.status<>'outstanding' THEN RAISE EXCEPTION 'Obligation mismatch or closed' USING ERRCODE='23514'; END IF;
 END IF;
 finished:=pg_catalog.clock_timestamp();
 UPDATE public.checklist_runs SET status=p_status,completed_at=finished WHERE id=r.id RETURNING * INTO r;
 IF p_status='completed' AND r.obligation_id IS NOT NULL THEN
  UPDATE public.compliance_obligations SET completed_run_id=r.id,completed_at=finished,
   status=CASE WHEN finished<=due_at THEN 'completed_on_time' ELSE 'completed_late' END,
   updated_at=finished WHERE id=r.obligation_id;
  INSERT INTO public.compliance_obligation_events(obligation_id,action,reason,actor_id)
   VALUES(r.obligation_id,'completion_linked','Authenticated checklist completion',actor_id);
  SELECT * INTO s FROM public.compliance_schedule_versions WHERE id=o.schedule_version_id;
  IF s.frequency='weekly' AND s.schedule_mode='previous_completion' THEN
   next_date:=(finished AT TIME ZONE s.timezone)::date+7;
   IF next_date>=s.effective_from AND (s.effective_until IS NULL OR next_date<=s.effective_until)
    AND EXISTS(SELECT 1 FROM public.compliance_schedule_machines a WHERE a.id=o.schedule_machine_id
     AND a.effective_from<=next_date AND (a.effective_until IS NULL OR a.effective_until>=next_date)) THEN
    INSERT INTO public.compliance_obligations
     (schedule_version_id,template_id,schedule_machine_id,machine_id,occurrence_key,nominal_date,due_at)
    VALUES(s.id,o.template_id,o.schedule_machine_id,o.machine_id,
     s.id::text||':'||o.machine_id::text||':'||next_date::text,next_date,
     (next_date::timestamp+s.due_local_time) AT TIME ZONE s.timezone)
    ON CONFLICT(schedule_version_id,machine_id,occurrence_key) DO NOTHING;
   END IF;
  END IF;
 END IF;
 RETURN pg_catalog.jsonb_build_object('run',pg_catalog.to_jsonb(r));
END $fn$;
REVOKE ALL ON FUNCTION public.complete_checklist_run_with_compliance(uuid,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.complete_checklist_run_with_compliance(uuid,text) TO authenticated;
COMMIT;
