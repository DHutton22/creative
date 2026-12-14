-- Creative Composites compliance runtime test (extended)
-- Supabase Local ONLY. Requires: test baseline, compliance schema, release migration.
-- Runs inside one transaction and rolls back every synthetic record.
-- JWT claims are simulated with request.jwt.claim.* settings; this is NOT a real
-- HTTP authentication test (see docs/RELEASE.md for the signed-session gate).
--
-- Covers: daily + weekly obligation generation (incl. weekends, BST, idempotence,
-- invalid windows), service-role-only generation, authentication and
-- authorization on start/complete, claiming and double-claim prevention,
-- required answers and photographs, on-time/late classification, abort,
-- obligations closed mid-run, supervisor completion and weekly chain repair.
\set ON_ERROR_STOP on
BEGIN;

-- ------------------------------------------------------------
-- Test helpers (session-local; they vanish with the connection)
-- ------------------------------------------------------------
CREATE FUNCTION pg_temp.id(p text) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$
 SELECT CASE p
  WHEN 'op1' THEN '81000000-0000-4000-8000-000000000001'
  WHEN 'op2' THEN '81000000-0000-4000-8000-000000000002'
  WHEN 'sup' THEN '81000000-0000-4000-8000-000000000003'
  WHEN 'm1'  THEN '82000000-0000-4000-8000-000000000001'
  WHEN 'm2'  THEN '82000000-0000-4000-8000-000000000002'
  WHEN 't_daily'  THEN '83000000-0000-4000-8000-000000000001'
  WHEN 't_weekly' THEN '83000000-0000-4000-8000-000000000002'
  WHEN 't_items'  THEN '83000000-0000-4000-8000-000000000003'
  WHEN 't_hist'   THEN '83000000-0000-4000-8000-000000000004'
  WHEN 't_bound'  THEN '83000000-0000-4000-8000-000000000005'
  WHEN 'a_daily'  THEN '85000000-0000-4000-8000-000000000003'
  WHEN 'a_weekly' THEN '85000000-0000-4000-8000-000000000004'
  WHEN 'a_items'  THEN '85000000-0000-4000-8000-000000000005'
 END::uuid
$$;

CREATE FUNCTION pg_temp.act_as(p_role text, p_sub uuid) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
 PERFORM set_config('request.jwt.claim.role', p_role, true);
 PERFORM set_config('request.jwt.claim.sub', COALESCE(p_sub::text, ''), true);
END $$;

CREATE FUNCTION pg_temp.put(k text, v text) RETURNS void LANGUAGE sql AS $$
 SELECT set_config('ctx.' || k, v, true) $$;
CREATE FUNCTION pg_temp.get(k text) RETURNS text LANGUAGE sql AS $$
 SELECT current_setting('ctx.' || k) $$;

CREATE FUNCTION pg_temp.chk(p_label text, p_ok boolean) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
 IF p_ok IS NOT TRUE THEN RAISE EXCEPTION 'FAIL: %', p_label; END IF;
 RAISE NOTICE 'ok: %', p_label;
END $$;

-- Runs p_sql, requires it to fail with p_state, returns the error DETAIL.
CREATE FUNCTION pg_temp.expect_error(p_label text, p_sql text, p_state text)
RETURNS text LANGUAGE plpgsql AS $$
DECLARE v_state text; v_detail text; v_msg text;
BEGIN
 BEGIN
  EXECUTE p_sql;
 EXCEPTION WHEN OTHERS THEN
  GET STACKED DIAGNOSTICS v_state = RETURNED_SQLSTATE, v_detail = PG_EXCEPTION_DETAIL,
                          v_msg = MESSAGE_TEXT;
  IF v_state <> p_state THEN
   RAISE EXCEPTION 'FAIL: % - expected SQLSTATE % but got % (%)', p_label, p_state, v_state, v_msg;
  END IF;
  RAISE NOTICE 'ok: % [%]', p_label, v_msg;
  RETURN COALESCE(v_detail, '');
 END;
 RAISE EXCEPTION 'FAIL: % - expected SQLSTATE % but statement succeeded', p_label, p_state;
END $$;

-- Security-definer inspection/mutation helpers: the compliance tables are
-- closed to browser roles, so the test reaches them as the owner.
CREATE FUNCTION pg_temp.obl_row(p_obl uuid) RETURNS public.compliance_obligations
LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
 SELECT o FROM public.compliance_obligations o WHERE o.id = p_obl $$;

CREATE FUNCTION pg_temp.obl_find(p_template uuid, p_machine uuid, p_nominal date)
RETURNS uuid LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
 SELECT id FROM public.compliance_obligations
 WHERE template_id = p_template AND machine_id = p_machine AND nominal_date = p_nominal
 ORDER BY due_at, id LIMIT 1 $$;

CREATE FUNCTION pg_temp.obl_count(p_template uuid, p_machine uuid DEFAULT NULL)
RETURNS bigint LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
 SELECT count(*) FROM public.compliance_obligations
 WHERE template_id = p_template AND (p_machine IS NULL OR machine_id = p_machine) $$;

CREATE FUNCTION pg_temp.obl_open_count(p_assignment uuid)
RETURNS bigint LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
 SELECT count(*) FROM public.compliance_obligations
 WHERE schedule_machine_id = p_assignment AND status = 'outstanding' $$;

CREATE FUNCTION pg_temp.run_obl(p_run uuid) RETURNS uuid
LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
 SELECT obligation_id FROM public.checklist_runs WHERE id = p_run $$;

CREATE FUNCTION pg_temp.run_status(p_run uuid) RETURNS text
LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
 SELECT status::text FROM public.checklist_runs WHERE id = p_run $$;

CREATE FUNCTION pg_temp.run_due(p_run uuid) RETURNS timestamptz
LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
 SELECT due_date FROM public.checklist_runs WHERE id = p_run $$;

CREATE FUNCTION pg_temp.evt(p_obl uuid, p_action text DEFAULT NULL) RETURNS bigint
LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
 SELECT count(*) FROM public.compliance_obligation_events
 WHERE obligation_id = p_obl AND (p_action IS NULL OR action = p_action) $$;

CREATE FUNCTION pg_temp.set_due(p_obl uuid, p_offset interval) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
 UPDATE public.compliance_obligations SET due_at = now() + p_offset WHERE id = p_obl $$;

CREATE FUNCTION pg_temp.add_obl(p_assignment uuid, p_key text) RETURNS uuid
LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
 INSERT INTO public.compliance_obligations
  (schedule_version_id, template_id, schedule_machine_id, machine_id,
   occurrence_key, nominal_date, due_at)
 SELECT v.id, v.template_id, a.id, a.machine_id, p_key,
        (now() AT TIME ZONE 'Europe/London')::date, now() + interval '2 hours'
 FROM public.compliance_schedule_machines a
 JOIN public.compliance_schedule_versions v ON v.id = a.schedule_version_id
 WHERE a.id = p_assignment
 RETURNING id $$;

CREATE FUNCTION pg_temp.exclude_obl(p_obl uuid, p_user uuid) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
 UPDATE public.compliance_obligations
 SET status = 'excluded', decision_reason = 'test exclusion',
     decided_by = p_user, decided_at = now()
 WHERE id = p_obl $$;

CREATE FUNCTION pg_temp.add_answer(p_run uuid, p_item text, p_value jsonb, p_photo text DEFAULT NULL)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
 INSERT INTO public.checklist_answers (run_id, section_id, item_id, value, photo_url)
 VALUES (p_run, 's1', p_item, p_value, p_photo)
 ON CONFLICT (run_id, item_id)
 DO UPDATE SET value = EXCLUDED.value, photo_url = EXCLUDED.photo_url $$;

CREATE FUNCTION pg_temp.dup_claim(p_obl uuid) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
 INSERT INTO public.checklist_runs (template_id, machine_id, user_id, status, started_at, obligation_id)
 VALUES ('83000000-0000-4000-8000-000000000001', '82000000-0000-4000-8000-000000000001',
         '81000000-0000-4000-8000-000000000001', 'in_progress', now(), p_obl) $$;

-- ------------------------------------------------------------
-- Fixtures (as table owner)
-- ------------------------------------------------------------
DO $fixture$
DECLARE
 v_today date := (now() AT TIME ZONE 'Europe/London')::date;
 v_items jsonb := '{"sections":[{"id":"s1","title":"Checks","items":[
   {"id":"q1","label":"Guard fitted","type":"yes_no","required":true},
   {"id":"q2","label":"Optional note","type":"text","required":false},
   {"id":"q3","label":"Gauge photo","type":"yes_no","photoRequired":true},
   {"id":"q4","label":"Pressure","type":"numeric"},
   {"id":"q5","label":"Comment","type":"text"}]}]}';
 v_none jsonb := '{"sections":[]}';
BEGIN
 INSERT INTO auth.users (id,instance_id,aud,role,email,encrypted_password,created_at,updated_at)
 SELECT pg_temp.id(n),'00000000-0000-0000-0000-000000000000','authenticated','authenticated',
        n||'@example.invalid','',now(),now()
 FROM unnest(ARRAY['op1','op2','sup']) AS n;
 INSERT INTO public.users (id,email,name,role,created_at,updated_at) VALUES
  (pg_temp.id('op1'),'op1@example.invalid','Operator One','operator',now(),now()),
  (pg_temp.id('op2'),'op2@example.invalid','Operator Two','operator',now(),now()),
  (pg_temp.id('sup'),'sup@example.invalid','Supervisor','supervisor',now(),now());
 INSERT INTO public.machines (id,name,status,risk_category,created_at,updated_at) VALUES
  (pg_temp.id('m1'),'Synthetic Machine One','available','normal',now(),now()),
  (pg_temp.id('m2'),'Synthetic Machine Two','available','normal',now(),now());
 INSERT INTO public.checklist_templates
  (id,name,type,status,json_definition,machine_id,version,created_at,updated_at) VALUES
  (pg_temp.id('t_daily'), 'Daily plain',  'safety','active',v_none, NULL,1,now(),now()),
  (pg_temp.id('t_weekly'),'Weekly plain', 'safety','active',v_none, NULL,1,now(),now()),
  (pg_temp.id('t_items'), 'Daily items',  'safety','active',v_items,NULL,1,now(),now()),
  (pg_temp.id('t_hist'),  'Daily history','safety','active',v_none, NULL,1,now(),now()),
  (pg_temp.id('t_bound'), 'Bound to M1',  'safety','active',v_none, pg_temp.id('m1'),1,now(),now());

 -- Fixed historic Mon-Fri schedule, 16:00 London, two machines.
 INSERT INTO public.compliance_schedule_versions
  (id,template_id,version,frequency,anchor_date,due_local_time,effective_from,schedule_mode,operating_weekdays)
 VALUES ('84000000-0000-4000-8000-000000000001',pg_temp.id('t_hist'),1,'daily',
         DATE '2026-12-07','16:00',DATE '2026-12-07','fixed_schedule',ARRAY[1,2,3,4,5]::smallint[]);
 INSERT INTO public.compliance_schedule_machines (id,schedule_version_id,machine_id,effective_from) VALUES
  ('85000000-0000-4000-8000-000000000001','84000000-0000-4000-8000-000000000001',pg_temp.id('m1'),DATE '2026-12-07'),
  ('85000000-0000-4000-8000-000000000002','84000000-0000-4000-8000-000000000001',pg_temp.id('m2'),DATE '2026-12-07');

 -- Every-day schedules anchored today (weekday independent).
 INSERT INTO public.compliance_schedule_versions
  (id,template_id,version,frequency,anchor_date,due_local_time,effective_from,schedule_mode,operating_weekdays)
 VALUES
  ('84000000-0000-4000-8000-000000000002',pg_temp.id('t_daily'),1,'daily',v_today,'16:00',v_today,
   'fixed_schedule',ARRAY[1,2,3,4,5,6,7]::smallint[]),
  ('84000000-0000-4000-8000-000000000004',pg_temp.id('t_items'),1,'daily',v_today,'16:00',v_today,
   'fixed_schedule',ARRAY[1,2,3,4,5,6,7]::smallint[]);
 INSERT INTO public.compliance_schedule_machines (id,schedule_version_id,machine_id,effective_from) VALUES
  (pg_temp.id('a_daily'),'84000000-0000-4000-8000-000000000002',pg_temp.id('m1'),v_today),
  (pg_temp.id('a_items'),'84000000-0000-4000-8000-000000000004',pg_temp.id('m2'),v_today);

 -- Rolling weekly requirement, first due on a fixed past date (so it is overdue).
 INSERT INTO public.compliance_schedule_versions
  (id,template_id,version,frequency,anchor_date,due_local_time,effective_from,schedule_mode,operating_weekdays)
 VALUES ('84000000-0000-4000-8000-000000000003',pg_temp.id('t_weekly'),1,'weekly',
         DATE '2026-12-08','16:00',DATE '2026-12-08','previous_completion',ARRAY[1,2,3,4,5]::smallint[]);
 INSERT INTO public.compliance_schedule_machines (id,schedule_version_id,machine_id,effective_from) VALUES
  (pg_temp.id('a_weekly'),'84000000-0000-4000-8000-000000000003',pg_temp.id('m1'),DATE '2026-12-08');
END
$fixture$;

-- ============================================================
-- PHASE 1: generation (service role)
-- ============================================================
SET LOCAL ROLE service_role;
SELECT pg_temp.act_as('service_role', NULL);

DO $gen$
DECLARE v_n integer; v_row public.compliance_obligations;
BEGIN
 -- Mon 7 Dec .. Sun 13 Dec 2026
 PERFORM public.generate_compliance_obligations(DATE '2026-12-07', DATE '2026-12-13');
 PERFORM pg_temp.chk('daily weekday schedule: 5 weekdays x 2 machines = 10',
   pg_temp.obl_count(pg_temp.id('t_hist')) = 10);
 PERFORM pg_temp.chk('no obligation generated on Sat/Sun',
   pg_temp.obl_find(pg_temp.id('t_hist'), pg_temp.id('m1'), DATE '2026-12-12') IS NULL
   AND pg_temp.obl_find(pg_temp.id('t_hist'), pg_temp.id('m1'), DATE '2026-12-13') IS NULL);
 v_row := pg_temp.obl_row(pg_temp.obl_find(pg_temp.id('t_hist'), pg_temp.id('m1'), DATE '2026-12-07'));
 PERFORM pg_temp.chk('GMT due time is 16:00 UTC', v_row.due_at = TIMESTAMPTZ '2026-12-07 16:00:00+00');
 PERFORM pg_temp.chk('new obligations start outstanding', v_row.status = 'outstanding');

 PERFORM pg_temp.chk('rolling weekly: exactly one initial obligation, on the anchor date',
   pg_temp.obl_count(pg_temp.id('t_weekly')) = 1
   AND pg_temp.obl_find(pg_temp.id('t_weekly'), pg_temp.id('m1'), DATE '2026-12-08') IS NOT NULL);

 v_n := public.generate_compliance_obligations(DATE '2026-12-07', DATE '2026-12-13');
 PERFORM pg_temp.chk('generation is idempotent (re-run creates nothing)', v_n = 0);

 -- BST: 16:00 London is 15:00 UTC in June. Monday 7 June 2027.
 PERFORM public.generate_compliance_obligations(DATE '2027-06-07', DATE '2027-06-07');
 v_row := pg_temp.obl_row(pg_temp.obl_find(pg_temp.id('t_hist'), pg_temp.id('m1'), DATE '2027-06-07'));
 PERFORM pg_temp.chk('BST due time is 15:00 UTC', v_row.due_at = TIMESTAMPTZ '2027-06-07 15:00:00+00');

 PERFORM pg_temp.expect_error('window end before start rejected',
   $q$SELECT public.generate_compliance_obligations(DATE '2026-12-10', DATE '2026-12-09')$q$, '22023');
 PERFORM pg_temp.expect_error('window longer than 31 days rejected',
   $q$SELECT public.generate_compliance_obligations(DATE '2026-12-01', DATE '2027-02-01')$q$, '22023');

 -- Today's obligations for the start/complete scenarios.
 PERFORM public.generate_compliance_obligations(
   (now() AT TIME ZONE 'Europe/London')::date, (now() AT TIME ZONE 'Europe/London')::date);
 PERFORM pg_temp.chk('today: one obligation for daily plain / M1',
   pg_temp.obl_find(pg_temp.id('t_daily'), pg_temp.id('m1'), (now() AT TIME ZONE 'Europe/London')::date) IS NOT NULL);
 PERFORM pg_temp.chk('today: one obligation for daily items / M2',
   pg_temp.obl_find(pg_temp.id('t_items'), pg_temp.id('m2'), (now() AT TIME ZONE 'Europe/London')::date) IS NOT NULL);
END
$gen$;

RESET ROLE;

-- ============================================================
-- PHASE 2: authentication and authorization (authenticated role)
-- ============================================================
SET LOCAL ROLE authenticated;
SELECT pg_temp.act_as('authenticated', NULL);

DO $authn$
BEGIN
 PERFORM pg_temp.expect_error('unauthenticated start rejected',
   format($q$SELECT public.start_checklist_run_with_compliance(%L,%L)$q$, pg_temp.id('t_daily'), pg_temp.id('m1')), '42501');
 PERFORM pg_temp.expect_error('browser role cannot call the generator',
   $q$SELECT public.generate_compliance_obligations(DATE '2026-12-07', DATE '2026-12-07')$q$, '42501');
END
$authn$;

SELECT pg_temp.act_as('authenticated', pg_temp.id('op1'));

DO $authz$
BEGIN
 PERFORM pg_temp.expect_error('unknown template rejected',
   format($q$SELECT public.start_checklist_run_with_compliance(%L,%L)$q$,
          '99999999-9999-4999-8999-999999999999', pg_temp.id('m1')), '42501');
 PERFORM pg_temp.expect_error('template bound to another machine rejected',
   format($q$SELECT public.start_checklist_run_with_compliance(%L,%L)$q$, pg_temp.id('t_bound'), pg_temp.id('m2')), '42501');
 PERFORM pg_temp.expect_error('missing machine rejected',
   format($q$SELECT public.start_checklist_run_with_compliance(%L,%L)$q$,
          pg_temp.id('t_daily'), '99999999-9999-4999-8999-999999999999'), '42501');
 PERFORM pg_temp.expect_error('unknown run rejected without revealing existence',
   $q$SELECT public.complete_checklist_run_with_compliance('99999999-9999-4999-8999-999999999999','completed')$q$, '42501');
 PERFORM pg_temp.expect_error('invalid status rejected',
   $q$SELECT public.complete_checklist_run_with_compliance('99999999-9999-4999-8999-999999999999','banana')$q$, '22023');
END
$authz$;

-- ============================================================
-- PHASE 3: start, claim, complete (operator one)
-- ============================================================
DO $daily$
DECLARE
 v_today date := (now() AT TIME ZONE 'Europe/London')::date;
 v_obl uuid := pg_temp.obl_find(pg_temp.id('t_daily'), pg_temp.id('m1'), (now() AT TIME ZONE 'Europe/London')::date);
 v_start jsonb; v_run uuid; v_run2 uuid; v_done jsonb;
BEGIN
 v_start := public.start_checklist_run_with_compliance(pg_temp.id('t_daily'), pg_temp.id('m1'), 'JOB-1');
 v_run := (v_start ->> 'runId')::uuid;
 PERFORM pg_temp.chk('start returns run id and claimed obligation',
   v_run IS NOT NULL AND (v_start ->> 'obligationId')::uuid = v_obl);
 PERFORM pg_temp.chk('run is linked to today''s obligation', pg_temp.run_obl(v_run) = v_obl);
 PERFORM pg_temp.chk('claimed obligation stays outstanding until completed',
   (pg_temp.obl_row(v_obl)).status = 'outstanding');
 PERFORM pg_temp.chk('run inherits the obligation due time',
   pg_temp.run_due(v_run) = (pg_temp.obl_row(v_obl)).due_at);
 PERFORM pg_temp.put('daily_run', v_run::text);

 -- A second start for the same check must not steal or double-claim.
 v_run2 := (public.start_checklist_run_with_compliance(pg_temp.id('t_daily'), pg_temp.id('m1')) ->> 'runId')::uuid;
 PERFORM pg_temp.chk('second start while claimed is unscheduled', pg_temp.run_obl(v_run2) IS NULL);
 PERFORM pg_temp.put('daily_run2', v_run2::text);
 PERFORM pg_temp.expect_error('database refuses a second active claim',
   format($q$SELECT pg_temp.dup_claim(%L)$q$, v_obl), '23505');

 -- Completed before the deadline => on time.
 PERFORM pg_temp.set_due(v_obl, interval '1 hour');
 v_done := public.complete_checklist_run_with_compliance(v_run, 'completed');
 PERFORM pg_temp.chk('completion returns the completed run', v_done -> 'run' ->> 'status' = 'completed');
 PERFORM pg_temp.chk('completed before due => completed_on_time',
   (pg_temp.obl_row(v_obl)).status = 'completed_on_time'
   AND (pg_temp.obl_row(v_obl)).completed_run_id = v_run
   AND (pg_temp.obl_row(v_obl)).completed_at IS NOT NULL);
 PERFORM pg_temp.chk('one audit event written', pg_temp.evt(v_obl, 'completion_linked') = 1);
 PERFORM public.complete_checklist_run_with_compliance(v_run, 'completed');
 PERFORM pg_temp.chk('repeat completion is idempotent (no duplicate event)', pg_temp.evt(v_obl) = 1);
 PERFORM pg_temp.expect_error('finished run cannot be aborted',
   format($q$SELECT public.complete_checklist_run_with_compliance(%L,'aborted')$q$, v_run), '23514');

 -- An unscheduled run completes without touching any obligation.
 PERFORM public.complete_checklist_run_with_compliance(v_run2, 'completed');
 PERFORM pg_temp.chk('unscheduled run completes normally', pg_temp.run_status(v_run2) = 'completed');
 PERFORM pg_temp.chk('...and creates no event on the claimed obligation', pg_temp.evt(v_obl) = 1);
END
$daily$;

-- Late classification: a fresh obligation whose deadline has already passed.
DO $late$
DECLARE
 v_obl uuid; v_run uuid;
BEGIN
 v_obl := pg_temp.add_obl(pg_temp.id('a_daily'), 'late-case');
 PERFORM pg_temp.set_due(v_obl, interval '-1 hour');
 v_run := (public.start_checklist_run_with_compliance(pg_temp.id('t_daily'), pg_temp.id('m1')) ->> 'runId')::uuid;
 PERFORM pg_temp.chk('next outstanding obligation is claimed', pg_temp.run_obl(v_run) = v_obl);
 PERFORM public.complete_checklist_run_with_compliance(v_run, 'completed');
 PERFORM pg_temp.chk('completed after due => completed_late', (pg_temp.obl_row(v_obl)).status = 'completed_late');
END
$late$;

-- Abort never completes an obligation and releases the claim.
DO $abort$
DECLARE
 v_obl uuid; v_run uuid; v_again uuid;
BEGIN
 v_obl := pg_temp.add_obl(pg_temp.id('a_daily'), 'abort-case');
 v_run := (public.start_checklist_run_with_compliance(pg_temp.id('t_daily'), pg_temp.id('m1')) ->> 'runId')::uuid;
 PERFORM pg_temp.chk('abort case: obligation claimed', pg_temp.run_obl(v_run) = v_obl);
 PERFORM public.complete_checklist_run_with_compliance(v_run, 'aborted');
 PERFORM pg_temp.chk('aborted run is aborted', pg_temp.run_status(v_run) = 'aborted');
 PERFORM pg_temp.chk('aborted run does NOT complete the obligation', (pg_temp.obl_row(v_obl)).status = 'outstanding');
 PERFORM pg_temp.chk('abort is audited', pg_temp.evt(v_obl, 'run_aborted') = 1);
 v_again := (public.start_checklist_run_with_compliance(pg_temp.id('t_daily'), pg_temp.id('m1')) ->> 'runId')::uuid;
 PERFORM pg_temp.chk('obligation can be claimed again after an abort', pg_temp.run_obl(v_again) = v_obl);
 PERFORM public.complete_checklist_run_with_compliance(v_again, 'completed');
 PERFORM pg_temp.chk('...and then completes', (pg_temp.obl_row(v_obl)).status IN ('completed_on_time','completed_late'));
END
$abort$;

-- Obligation closed by an administrator while the operator is mid-checklist.
DO $closed$
DECLARE
 v_obl uuid; v_run uuid;
BEGIN
 v_obl := pg_temp.add_obl(pg_temp.id('a_daily'), 'closed-mid-run');
 v_run := (public.start_checklist_run_with_compliance(pg_temp.id('t_daily'), pg_temp.id('m1')) ->> 'runId')::uuid;
 PERFORM pg_temp.chk('closed-mid-run case: obligation claimed', pg_temp.run_obl(v_run) = v_obl);
 PERFORM pg_temp.exclude_obl(v_obl, pg_temp.id('sup'));
 PERFORM public.complete_checklist_run_with_compliance(v_run, 'completed');
 PERFORM pg_temp.chk('operator can still finish their checklist', pg_temp.run_status(v_run) = 'completed');
 PERFORM pg_temp.chk('the administrator decision is left untouched', (pg_temp.obl_row(v_obl)).status = 'excluded');
 PERFORM pg_temp.chk('the unlinked completion is audited', pg_temp.evt(v_obl, 'completion_not_linked') = 1);
END
$closed$;

-- ============================================================
-- Rolling weekly requirement
-- ============================================================
DO $weekly$
DECLARE
 v_first uuid := pg_temp.obl_find(pg_temp.id('t_weekly'), pg_temp.id('m1'), DATE '2026-12-08');
 v_today date := (now() AT TIME ZONE 'Europe/London')::date;
 v_run uuid; v_next uuid; v_run2 uuid;
BEGIN
 v_run := (public.start_checklist_run_with_compliance(pg_temp.id('t_weekly'), pg_temp.id('m1')) ->> 'runId')::uuid;
 PERFORM pg_temp.chk('an overdue weekly obligation is claimed', pg_temp.run_obl(v_run) = v_first);
 PERFORM public.complete_checklist_run_with_compliance(v_run, 'completed');
 PERFORM pg_temp.chk('late weekly completion => completed_late', (pg_temp.obl_row(v_first)).status = 'completed_late');
 PERFORM pg_temp.chk('chain continues: exactly one new open obligation',
   pg_temp.obl_count(pg_temp.id('t_weekly')) = 2 AND pg_temp.obl_open_count(pg_temp.id('a_weekly')) = 1);
 SELECT id INTO v_next FROM (
   SELECT pg_temp.obl_find(pg_temp.id('t_weekly'), pg_temp.id('m1'), v_today + 7) AS id) x;
 PERFORM pg_temp.chk('next weekly obligation is 7 London days after completion', v_next IS NOT NULL);
 PERFORM pg_temp.chk('next weekly obligation is due 16:00 London that day',
   (pg_temp.obl_row(v_next)).due_at = ((v_today + 7)::timestamp + TIME '16:00') AT TIME ZONE 'Europe/London');
 v_run2 := (public.start_checklist_run_with_compliance(pg_temp.id('t_weekly'), pg_temp.id('m1')) ->> 'runId')::uuid;
 PERFORM pg_temp.chk('a not-yet-due weekly obligation is not claimed early', pg_temp.run_obl(v_run2) IS NULL);
 PERFORM pg_temp.put('weekly_next', v_next::text);
END
$weekly$;

-- ============================================================
-- Required answers and photographs
-- ============================================================
DO $answers$
DECLARE
 v_obl uuid := pg_temp.obl_find(pg_temp.id('t_items'), pg_temp.id('m2'), (now() AT TIME ZONE 'Europe/London')::date);
 v_run uuid; v_detail text;
BEGIN
 v_run := (public.start_checklist_run_with_compliance(pg_temp.id('t_items'), pg_temp.id('m2')) ->> 'runId')::uuid;
 PERFORM pg_temp.chk('items case: obligation claimed', pg_temp.run_obl(v_run) = v_obl);

 v_detail := pg_temp.expect_error('completion with no answers rejected',
   format($q$SELECT public.complete_checklist_run_with_compliance(%L,'completed')$q$, v_run), '23514');
 PERFORM pg_temp.chk('missing items listed; "required:false" item not required',
   v_detail = 'q1,q3,q4,q5');
 PERFORM pg_temp.chk('rejection changes nothing',
   pg_temp.run_status(v_run) = 'in_progress' AND (pg_temp.obl_row(v_obl)).status = 'outstanding'
   AND pg_temp.evt(v_obl) = 0);

 PERFORM pg_temp.add_answer(v_run, 'q1', 'false'::jsonb);   -- boolean false IS an answer
 PERFORM pg_temp.add_answer(v_run, 'q4', '0'::jsonb);       -- numeric zero IS an answer
 PERFORM pg_temp.add_answer(v_run, 'q5', '""'::jsonb);      -- blank text is NOT
 PERFORM pg_temp.add_answer(v_run, 'q3', 'true'::jsonb);    -- answered but photo missing
 v_detail := pg_temp.expect_error('false / zero accepted; blank text and missing photo still rejected',
   format($q$SELECT public.complete_checklist_run_with_compliance(%L,'completed')$q$, v_run), '23514');
 PERFORM pg_temp.chk('only the blank text and the photo remain', v_detail = 'q3,q5');

 PERFORM pg_temp.add_answer(v_run, 'q5', '"all good"'::jsonb);
 PERFORM pg_temp.add_answer(v_run, 'q3', 'true'::jsonb, 'https://example.invalid/photo.jpg');
 PERFORM public.complete_checklist_run_with_compliance(v_run, 'completed');
 PERFORM pg_temp.chk('completes once every required answer and photo is present',
   pg_temp.run_status(v_run) = 'completed'
   AND (pg_temp.obl_row(v_obl)).status IN ('completed_on_time','completed_late'));
END
$answers$;

-- ============================================================
-- PHASE 4: other users (ownership and supervisor)
-- ============================================================
SELECT pg_temp.act_as('authenticated', pg_temp.id('op2'));

DO $owner$
DECLARE
 v_obl uuid := pg_temp.add_obl(pg_temp.id('a_daily'), 'ownership-case');
 v_run uuid;
BEGIN
 v_run := (public.start_checklist_run_with_compliance(pg_temp.id('t_daily'), pg_temp.id('m1')) ->> 'runId')::uuid;
 PERFORM pg_temp.chk('operator two claims their own obligation', pg_temp.run_obl(v_run) = v_obl);
 PERFORM pg_temp.put('op2_run', v_run::text);
END
$owner$;

SELECT pg_temp.act_as('authenticated', pg_temp.id('op1'));
DO $other$
BEGIN
 PERFORM pg_temp.expect_error('an operator cannot complete someone else''s run',
   format($q$SELECT public.complete_checklist_run_with_compliance(%L,'completed')$q$, pg_temp.get('op2_run')), '42501');
 PERFORM pg_temp.chk('...and the run is untouched', pg_temp.run_status(pg_temp.get('op2_run')::uuid) = 'in_progress');
END
$other$;

SELECT pg_temp.act_as('authenticated', pg_temp.id('sup'));
DO $super$
BEGIN
 PERFORM public.complete_checklist_run_with_compliance(pg_temp.get('op2_run')::uuid, 'completed');
 PERFORM pg_temp.chk('a supervisor can complete an operator''s run',
   pg_temp.run_status(pg_temp.get('op2_run')::uuid) = 'completed');
END
$super$;

RESET ROLE;

-- ============================================================
-- PHASE 5: generator after real activity (service role)
-- ============================================================
SET LOCAL ROLE service_role;
SELECT pg_temp.act_as('service_role', NULL);

DO $after$
DECLARE
 v_today date := (now() AT TIME ZONE 'Europe/London')::date;
 v_next uuid := pg_temp.get('weekly_next')::uuid;
 v_n integer; v_before bigint;
BEGIN
 v_n := public.generate_compliance_obligations(v_today, v_today);
 PERFORM pg_temp.chk('re-running the generator after activity creates nothing new', v_n = 0);
 PERFORM pg_temp.chk('...and the weekly chain still has exactly one open obligation',
   pg_temp.obl_open_count(pg_temp.id('a_weekly')) = 1);

 -- Repair: the open weekly obligation is closed some other way; the chain must not die.
 PERFORM pg_temp.exclude_obl(v_next, pg_temp.id('sup'));
 PERFORM pg_temp.chk('weekly chain is empty after exclusion', pg_temp.obl_open_count(pg_temp.id('a_weekly')) = 0);
 v_before := pg_temp.obl_count(pg_temp.id('t_weekly'));
 PERFORM public.generate_compliance_obligations(v_today, v_today);
 PERFORM pg_temp.chk('generator repairs a broken weekly chain',
   pg_temp.obl_count(pg_temp.id('t_weekly')) = v_before + 1
   AND pg_temp.obl_open_count(pg_temp.id('a_weekly')) = 1);
END
$after$;

RESET ROLE;
DO $done$ BEGIN RAISE NOTICE 'PASS: compliance runtime test'; END $done$;
ROLLBACK;
