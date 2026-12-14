-- Creative Composites compliance functional test
-- Supabase Local ONLY. Requires test baseline, compliance schema and release migration.
-- Runs inside a transaction and rolls back all synthetic records.
-- JWT claims are simulated; this is NOT a real HTTP authentication test.
\set ON_ERROR_STOP on
BEGIN;

DO $fixture$
DECLARE
 v_actor uuid := '91000000-0000-4000-8000-000000000001';
 v_template uuid := '92000000-0000-4000-8000-000000000001';
 v_machine uuid := '93000000-0000-4000-8000-000000000001';
 v_schedule uuid := '94000000-0000-4000-8000-000000000001';
 v_assignment uuid := '95000000-0000-4000-8000-000000000001';
 v_obligation uuid := '96000000-0000-4000-8000-000000000001';
 v_today date := (now() AT TIME ZONE 'Europe/London')::date;
BEGIN
 INSERT INTO auth.users (id,instance_id,aud,role,email,encrypted_password,created_at,updated_at)
 VALUES (v_actor,'00000000-0000-0000-0000-000000000000','authenticated','authenticated',
         'synthetic-compliance@example.invalid','',now(),now());
 INSERT INTO public.users (id,email,name,role,created_at,updated_at)
 VALUES (v_actor,'synthetic-compliance@example.invalid','Synthetic Compliance Operator',
         'operator',now(),now());
 INSERT INTO public.machines (id,name,status,risk_category,created_at,updated_at)
 VALUES (v_machine,'Synthetic JunAir Test Machine','available','normal',now(),now());
 INSERT INTO public.checklist_templates
  (id,name,type,status,json_definition,machine_id,version,created_at,updated_at)
 VALUES (v_template,'Synthetic Daily Test','safety','active',
  '{"sections":[{"id":"s1","title":"Safety","items":[{"id":"q1","label":"Safety check","type":"yes_no","required":true}]}]}'::jsonb,
  v_machine,1,now(),now());
 INSERT INTO public.compliance_schedule_versions
  (id,template_id,version,frequency,anchor_date,due_local_time,effective_from,schedule_mode,operating_weekdays)
 VALUES (v_schedule,v_template,1,'daily',v_today,'16:00',v_today,
         'fixed_schedule',ARRAY[1,2,3,4,5]::smallint[]);
 INSERT INTO public.compliance_schedule_machines
  (id,schedule_version_id,machine_id,effective_from)
 VALUES (v_assignment,v_schedule,v_machine,v_today);
 INSERT INTO public.compliance_obligations
  (id,schedule_version_id,template_id,schedule_machine_id,machine_id,
   occurrence_key,nominal_date,due_at)
 VALUES (v_obligation,v_schedule,v_template,v_assignment,v_machine,
         'synthetic-daily',v_today,
         (v_today::timestamp+TIME '16:00') AT TIME ZONE 'Europe/London');
END $fixture$;

-- This fixture intentionally has no imported production RLS policies.
-- Security-definer test helpers inspect state without relying on missing SELECT policies.
-- They are session-local and disappear after this test session.
CREATE FUNCTION pg_temp.inspect_compliance_test(p_run uuid)
RETURNS TABLE(linked_obligation uuid, run_status text, obligation_status text, event_count bigint)
LANGUAGE sql SECURITY DEFINER SET search_path='' AS $fn$
 SELECT r.obligation_id,r.status::text,o.status::text,
        (SELECT count(*) FROM public.compliance_obligation_events e
         WHERE e.obligation_id=o.id)
 FROM public.checklist_runs r
 LEFT JOIN public.compliance_obligations o ON o.id=r.obligation_id
 WHERE r.id=p_run;
$fn$;

CREATE FUNCTION pg_temp.clear_test_items(p_template uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $fn$
BEGIN
 UPDATE public.checklist_templates
 SET json_definition='{"sections":[]}'::jsonb
 WHERE id=p_template;
END $fn$;

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','91000000-0000-4000-8000-000000000001',true);
SELECT set_config('request.jwt.claim.role','authenticated',true);

DO $test$
DECLARE
 v_start jsonb;
 v_done jsonb;
 v_run uuid;
 v_link uuid;
 v_run_status text;
 v_obligation_status text;
 v_events bigint;
 v_rejected boolean:=false;
BEGIN
 v_start:=public.start_checklist_run_with_compliance(
  '92000000-0000-4000-8000-000000000001',
  '93000000-0000-4000-8000-000000000001',NULL);
 v_run:=(v_start->>'runId')::uuid;
 IF v_run IS NULL THEN RAISE EXCEPTION 'Start did not return runId'; END IF;

 SELECT linked_obligation,run_status,obligation_status,event_count
 INTO v_link,v_run_status,v_obligation_status,v_events
 FROM pg_temp.inspect_compliance_test(v_run);
 IF v_link IS DISTINCT FROM '96000000-0000-4000-8000-000000000001'::uuid THEN
  RAISE EXCEPTION 'Start link mismatch: run %, actual obligation %, expected %',
   v_run,v_link,'96000000-0000-4000-8000-000000000001';
 END IF;

 -- Missing required answer must be rejected atomically.
 BEGIN
  PERFORM public.complete_checklist_run_with_compliance(v_run,'completed');
 EXCEPTION WHEN check_violation THEN v_rejected:=true;
 END;
 IF NOT v_rejected THEN
  RAISE EXCEPTION 'Incomplete checklist was accepted';
 END IF;
 SELECT linked_obligation,run_status,obligation_status,event_count
 INTO v_link,v_run_status,v_obligation_status,v_events
 FROM pg_temp.inspect_compliance_test(v_run);
 IF v_run_status IS DISTINCT FROM 'in_progress' OR v_events<>0 THEN
  RAISE EXCEPTION 'Rejected completion mutated run or audit state';
 END IF;

 -- Isolated positive completion path. The synthetic baseline omits the real
 -- checklist_answers production schema, so answer persistence is not tested here.
 PERFORM pg_temp.clear_test_items('92000000-0000-4000-8000-000000000001');
 v_done:=public.complete_checklist_run_with_compliance(v_run,'completed');
 IF v_done->'run'->>'status' IS DISTINCT FROM 'completed' THEN
  RAISE EXCEPTION 'Completion did not return completed run';
 END IF;
 SELECT linked_obligation,run_status,obligation_status,event_count
 INTO v_link,v_run_status,v_obligation_status,v_events
 FROM pg_temp.inspect_compliance_test(v_run);
 IF v_run_status IS DISTINCT FROM 'completed'
    OR v_obligation_status NOT IN ('completed_on_time','completed_late')
    OR v_events<>1 THEN
  RAISE EXCEPTION 'Completion state mismatch: run %, obligation %, events %',
   v_run_status,v_obligation_status,v_events;
 END IF;

 PERFORM public.complete_checklist_run_with_compliance(v_run,'completed');
 SELECT event_count INTO v_events FROM pg_temp.inspect_compliance_test(v_run);
 IF v_events<>1 THEN RAISE EXCEPTION 'Idempotent completion created duplicate event'; END IF;
 RAISE NOTICE 'PASS: start, obligation link, incomplete rejection, completion, classification, idempotence';
END $test$;

RESET ROLE;
ROLLBACK;
