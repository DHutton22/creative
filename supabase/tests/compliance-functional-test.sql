-- Creative Composites: isolated functional transaction test
-- Run ONLY in Supabase Local after baseline, compliance schema and runtime functions.
-- All fixture changes roll back. Simulated JWT is not an end-to-end auth test.
\set ON_ERROR_STOP on
BEGIN;
DO $test$
DECLARE
 v_actor uuid := '91000000-0000-4000-8000-000000000001';
 v_template uuid := '92000000-0000-4000-8000-000000000001';
 v_machine uuid := '93000000-0000-4000-8000-000000000001';
 v_schedule uuid := '94000000-0000-4000-8000-000000000001';
 v_assignment uuid := '95000000-0000-4000-8000-000000000001';
 v_obligation uuid := '96000000-0000-4000-8000-000000000001';
 v_today date := (now() AT TIME ZONE 'Europe/London')::date;
 v_due timestamptz;
BEGIN
 IF to_regclass('public.compliance_obligations') IS NULL THEN
  RAISE EXCEPTION 'Compliance schema not loaded'; END IF;
 INSERT INTO auth.users(id,instance_id,aud,role,email,encrypted_password,created_at,updated_at)
 VALUES(v_actor,'00000000-0000-0000-0000-000000000000','authenticated','authenticated',
 'synthetic-compliance@example.invalid','',now(),now());
 INSERT INTO public.users(id,email,name,role,created_at,updated_at)
 VALUES(v_actor,'synthetic-compliance@example.invalid','Synthetic Compliance Operator','operator',now(),now());
 INSERT INTO public.machines(id,name,status,risk_category,created_at,updated_at)
 VALUES(v_machine,'Synthetic JunAir Test Machine','available','normal',now(),now());
 INSERT INTO public.checklist_templates
 (id,name,type,status,json_definition,machine_id,version,created_at,updated_at)
 VALUES(v_template,'Synthetic Daily Test','safety','active',
 '{"sections":[{"id":"s1","title":"Test","items":[{"id":"q1","label":"Safety check","type":"yes_no","required":true}]}]}'::jsonb,
 v_machine,1,now(),now());
 INSERT INTO public.compliance_schedule_versions
 (id,template_id,version,frequency,anchor_date,due_local_time,effective_from,schedule_mode,operating_weekdays)
 VALUES(v_schedule,v_template,1,'daily',v_today,'16:00',v_today,'fixed_schedule',ARRAY[1,2,3,4,5]::smallint[]);
 INSERT INTO public.compliance_schedule_machines(id,schedule_version_id,machine_id,effective_from)
 VALUES(v_assignment,v_schedule,v_machine,v_today);
 v_due:=(v_today::timestamp+TIME '16:00') AT TIME ZONE 'Europe/London';
 INSERT INTO public.compliance_obligations
 (id,schedule_version_id,template_id,schedule_machine_id,machine_id,occurrence_key,nominal_date,due_at)
 VALUES(v_obligation,v_schedule,v_template,v_assignment,v_machine,'synthetic-daily',v_today,v_due);
END $test$;
CREATE FUNCTION pg_temp.test_clear_items(p_template uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $fn$
BEGIN
 UPDATE public.checklist_templates SET json_definition='{"sections":[]}'::jsonb WHERE id=p_template;
END $fn$;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','91000000-0000-4000-8000-000000000001',true);
SELECT set_config('request.jwt.claim.role','authenticated',true);
DO $test$
DECLARE v_start jsonb; v_done jsonb; v_run uuid; v_status text; v_rejected boolean:=false;
BEGIN
 v_start:=public.start_checklist_run_with_compliance(
  '92000000-0000-4000-8000-000000000001',
  '93000000-0000-4000-8000-000000000001',NULL);
 v_run:=(v_start->>'runId')::uuid;
 IF v_run IS NULL THEN RAISE EXCEPTION 'Start did not return runId'; END IF;
 IF (SELECT obligation_id FROM public.checklist_runs WHERE id=v_run)
  IS DISTINCT FROM '96000000-0000-4000-8000-000000000001'::uuid THEN
  RAISE EXCEPTION 'Start did not link obligation'; END IF;
 -- An unanswered required item must prevent completion.
 BEGIN
  PERFORM public.complete_checklist_run_with_compliance(v_run,'completed');
 EXCEPTION WHEN check_violation THEN v_rejected:=true;
 END;
 IF NOT v_rejected THEN RAISE EXCEPTION 'Missing required answer was accepted'; END IF;
 IF (SELECT status FROM public.checklist_runs WHERE id=v_run)<>'in_progress' THEN
  RAISE EXCEPTION 'Failed completion changed run status'; END IF;
 -- This fixture does not reproduce the checklist_answers table. For the positive
 -- transaction test, remove the required item after verifying rejection.
 -- A separate answer-persistence test is required before production approval.
 PERFORM pg_temp.test_clear_items('92000000-0000-4000-8000-000000000001');
 v_done:=public.complete_checklist_run_with_compliance(v_run,'completed');
 IF v_done->'run'->>'status'<>'completed' THEN
  RAISE EXCEPTION 'Completion did not update run'; END IF;
 SELECT status INTO v_status FROM public.compliance_obligations
 WHERE id='96000000-0000-4000-8000-000000000001';
 IF v_status NOT IN ('completed_on_time','completed_late') THEN
  RAISE EXCEPTION 'Completion did not classify obligation'; END IF;
 PERFORM public.complete_checklist_run_with_compliance(v_run,'completed');
 IF (SELECT count(*) FROM public.compliance_obligation_events
  WHERE obligation_id='96000000-0000-4000-8000-000000000001')<>1 THEN
  RAISE EXCEPTION 'Duplicate completion event'; END IF;
 RAISE NOTICE 'PASS: start, link, incomplete rejection, completion, classification, idempotence';
END $test$;
RESET ROLE;
ROLLBACK;
