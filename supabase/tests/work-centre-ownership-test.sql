-- Run only against the synthetic fixture. All test writes roll back.
\set ON_ERROR_STOP on
BEGIN;
DO $$
BEGIN
  BEGIN
    DELETE FROM public.work_centres WHERE id = 'a1000000-0000-4000-8000-000000000002';
    RAISE EXCEPTION 'Unvalidated FK allowed deletion of a historical centre';
  EXCEPTION WHEN foreign_key_violation THEN NULL; END;
END $$;
ALTER TABLE public.checklist_runs VALIDATE CONSTRAINT checklist_runs_work_centre_snapshot_fkey;
ALTER TABLE public.checklist_templates VALIDATE CONSTRAINT checklist_templates_work_centre_fkey;
ALTER TABLE public.compliance_obligations VALIDATE CONSTRAINT compliance_obligations_work_centre_fkey;
UPDATE public.checklist_templates SET work_centre_id = 'a1000000-0000-4000-8000-000000000001'
WHERE id = 'a3000000-0000-4000-8000-000000000001';

DO $$
BEGIN
  IF (SELECT work_centre_id FROM public.checklist_runs WHERE id = 'a4000000-0000-4000-8000-000000000001') IS NOT NULL
     OR (SELECT work_centre_id FROM public.checklist_runs WHERE id = 'a4000000-0000-4000-8000-000000000002')
       IS DISTINCT FROM 'a1000000-0000-4000-8000-000000000002'::uuid THEN
    RAISE EXCEPTION 'Historical ownership changed';
  END IF;
END $$;

SELECT set_config('request.jwt.claim.sub','a0000000-0000-4000-8000-000000000001',true);
SELECT set_config('request.jwt.claim.role','authenticated',true);
SET LOCAL ROLE authenticated;
DO $$
DECLARE run_id uuid;
BEGIN
  IF (SELECT count(*) FROM public.machines) <> 1 THEN RAISE EXCEPTION 'Operator visibility changed'; END IF;
  BEGIN
    INSERT INTO public.checklist_runs(template_id,machine_id,user_id,status,started_at)
    VALUES ('a3000000-0000-4000-8000-000000000001','a2000000-0000-4000-8000-000000000002',auth.uid(),'in_progress',now());
    RAISE EXCEPTION 'Inaccessible machine was accepted';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  INSERT INTO public.checklist_runs(id,template_id,machine_id,user_id,status,started_at,work_centre_id)
  VALUES ('a4000000-0000-4000-8000-000000000003','a3000000-0000-4000-8000-000000000001',
    'a2000000-0000-4000-8000-000000000001',auth.uid(),'in_progress',now(),'a1000000-0000-4000-8000-000000000002');
  IF (SELECT work_centre_id FROM public.checklist_runs WHERE id = 'a4000000-0000-4000-8000-000000000003')
     IS DISTINCT FROM 'a1000000-0000-4000-8000-000000000001'::uuid THEN
    RAISE EXCEPTION 'Direct insert did not take authoritative snapshot';
  END IF;
  BEGIN
    UPDATE public.checklist_runs SET work_centre_id = NULL WHERE id = 'a4000000-0000-4000-8000-000000000003';
    RAISE EXCEPTION 'Snapshot was mutable';
  EXCEPTION WHEN check_violation THEN NULL; END;
  BEGIN
    UPDATE public.checklist_runs SET id = 'a4000000-0000-4000-8000-000000000099'
    WHERE id = 'a4000000-0000-4000-8000-000000000003';
    RAISE EXCEPTION 'Run identity was mutable';
  EXCEPTION WHEN check_violation THEN NULL; END;
  BEGIN
    UPDATE public.checklist_runs SET template_id = 'a3000000-0000-4000-8000-000000000002'
    WHERE id = 'a4000000-0000-4000-8000-000000000003';
    RAISE EXCEPTION 'Template was mutable';
  EXCEPTION WHEN check_violation THEN NULL; END;
  BEGIN
    DELETE FROM public.checklist_runs WHERE id = 'a4000000-0000-4000-8000-000000000001';
    RAISE EXCEPTION 'A historical run was deleted';
  EXCEPTION WHEN check_violation THEN
    IF SQLERRM = 'A historical run was deleted' THEN RAISE; END IF;
  END;
  INSERT INTO public.checklist_runs(id,template_id,machine_id,user_id,status,started_at)
  VALUES ('a4000000-0000-4000-8000-000000000004','a3000000-0000-4000-8000-000000000002',
    'a2000000-0000-4000-8000-000000000001',auth.uid(),'in_progress',now());
  IF (SELECT work_centre_id FROM public.checklist_runs WHERE id = 'a4000000-0000-4000-8000-000000000004') IS NOT NULL THEN
    RAISE EXCEPTION 'Unassigned template was guessed';
  END IF;
  run_id := (public.start_checklist_run_with_compliance('a3000000-0000-4000-8000-000000000001',
      'a2000000-0000-4000-8000-000000000001',NULL,NULL)->>'runId')::uuid;
  IF (SELECT work_centre_id FROM public.checklist_runs WHERE id = run_id)
    IS DISTINCT FROM 'a1000000-0000-4000-8000-000000000001'::uuid THEN
    RAISE EXCEPTION 'RPC insert did not snapshot ownership';
  END IF;
END $$;
RESET ROLE;

SELECT set_config('request.jwt.claim.sub','a0000000-0000-4000-8000-000000000002',true);
SET LOCAL ROLE authenticated;
DO $$
DECLARE changed integer;
BEGIN
  IF (SELECT count(*) FROM public.machines) <> 2 OR (SELECT count(*) FROM public.work_centres) <> 2 THEN
    RAISE EXCEPTION 'Maintenance lacks cross-centre read access';
  END IF;
  IF (SELECT count(*) FROM public.users) <> 1
     OR (SELECT count(*) FROM public.checklist_runs) <> 0
     OR (SELECT count(*) FROM public.checklist_answers) <> 0 THEN
    RAISE EXCEPTION 'Maintenance gained access to other employees or checklists';
  END IF;
  UPDATE public.machines SET name = 'modified' WHERE id = 'a2000000-0000-4000-8000-000000000002';
  GET DIAGNOSTICS changed = ROW_COUNT;
  IF changed <> 0 THEN RAISE EXCEPTION 'Maintenance gained machine write access'; END IF;
  INSERT INTO public.checklist_runs(id,template_id,machine_id,user_id,status,started_at)
  VALUES ('a4000000-0000-4000-8000-000000000005','a3000000-0000-4000-8000-000000000001',
    'a2000000-0000-4000-8000-000000000002',auth.uid(),'in_progress',now());
  IF (SELECT work_centre_id FROM public.checklist_runs WHERE id = 'a4000000-0000-4000-8000-000000000005') IS NOT NULL THEN
    RAISE EXCEPTION 'Conflicting configuration was guessed';
  END IF;
END $$;
RESET ROLE;

INSERT INTO public.compliance_schedule_versions(id,template_id,version,frequency,anchor_date,due_local_time,operating_weekdays,effective_from)
VALUES ('a5000000-0000-4000-8000-000000000001','a3000000-0000-4000-8000-000000000001',1,'daily',
  (now() AT TIME ZONE 'Europe/London')::date - 1,'23:59',ARRAY[1,2,3,4,5,6,7]::smallint[],
  (now() AT TIME ZONE 'Europe/London')::date - 1);
INSERT INTO public.compliance_schedule_machines(id,schedule_version_id,machine_id,effective_from)
VALUES ('a6000000-0000-4000-8000-000000000001','a5000000-0000-4000-8000-000000000001',
  'a2000000-0000-4000-8000-000000000001',(now() AT TIME ZONE 'Europe/London')::date - 1);
SELECT set_config('request.jwt.claim.role','service_role',true);
SET LOCAL ROLE service_role;
SELECT public.generate_compliance_obligations((now() AT TIME ZONE 'Europe/London')::date - 1,(now() AT TIME ZONE 'Europe/London')::date);
RESET ROLE;
DO $$
BEGIN
  IF (SELECT count(*) FROM public.compliance_obligations WHERE work_centre_id IS NULL) <> 1
     OR (SELECT count(*) FROM public.compliance_obligations WHERE work_centre_id = 'a1000000-0000-4000-8000-000000000001') <> 1 THEN
    RAISE EXCEPTION 'Obligation snapshots or catch-up unknown handling failed';
  END IF;
END $$;
SELECT set_config('request.jwt.claim.sub','a0000000-0000-4000-8000-000000000001',true);
SELECT set_config('request.jwt.claim.role','authenticated',true);
SET LOCAL ROLE authenticated;
DO $$
DECLARE run_id uuid;
BEGIN
  run_id := (public.start_checklist_run_with_compliance('a3000000-0000-4000-8000-000000000001',
    'a2000000-0000-4000-8000-000000000001',NULL,NULL)->>'runId')::uuid;
  IF (SELECT obligation_id FROM public.checklist_runs WHERE id = run_id) IS NULL THEN RAISE EXCEPTION 'Claim failed'; END IF;
  PERFORM public.complete_checklist_run_with_compliance(run_id,'completed');
END $$;
RESET ROLE;
DO $$
BEGIN
  IF (SELECT count(*) FROM public.compliance_obligations WHERE status IN ('completed_on_time','completed_late')) <> 1
     OR (SELECT count(*) FROM public.compliance_obligation_events WHERE action = 'completion_linked') <> 1 THEN
    RAISE EXCEPTION 'Completion or audit failed';
  END IF;
  BEGIN
    DELETE FROM public.compliance_obligations WHERE status = 'outstanding';
    RAISE EXCEPTION 'An obligation was deleted';
  EXCEPTION WHEN check_violation THEN
    IF SQLERRM = 'An obligation was deleted' THEN RAISE; END IF;
  END;
  BEGIN
    TRUNCATE public.checklist_runs CASCADE;
    RAISE EXCEPTION 'Run history was truncated';
  EXCEPTION WHEN check_violation THEN
    IF SQLERRM = 'Run history was truncated' THEN RAISE; END IF;
  END;
  BEGIN
    TRUNCATE public.compliance_obligations CASCADE;
    RAISE EXCEPTION 'Obligation history was truncated';
  EXCEPTION WHEN check_violation THEN
    IF SQLERRM = 'Obligation history was truncated' THEN RAISE; END IF;
  END;
END $$;

INSERT INTO public.checklist_templates(id,name,type,status,json_definition,version,created_at,updated_at,work_centre_id)
VALUES ('a3000000-0000-4000-8000-000000000003','Weekly','safety','active','{"sections":[]}',1,now(),now(),
  'a1000000-0000-4000-8000-000000000001');
INSERT INTO public.compliance_schedule_versions(id,template_id,version,frequency,schedule_mode,anchor_date,due_local_time,effective_from)
VALUES ('a5000000-0000-4000-8000-000000000002','a3000000-0000-4000-8000-000000000003',1,'weekly','previous_completion',
  (now() AT TIME ZONE 'Europe/London')::date,'23:59',(now() AT TIME ZONE 'Europe/London')::date);
INSERT INTO public.compliance_schedule_machines(id,schedule_version_id,machine_id,effective_from)
VALUES ('a6000000-0000-4000-8000-000000000002','a5000000-0000-4000-8000-000000000002',
  'a2000000-0000-4000-8000-000000000001',(now() AT TIME ZONE 'Europe/London')::date);
SELECT set_config('request.jwt.claim.role','service_role',true);
SET LOCAL ROLE service_role;
SELECT public.generate_compliance_obligations((now() AT TIME ZONE 'Europe/London')::date,(now() AT TIME ZONE 'Europe/London')::date);
RESET ROLE;
SELECT set_config('request.jwt.claim.role','authenticated',true);
SET LOCAL ROLE authenticated;
DO $$
DECLARE run_id uuid;
BEGIN
  run_id := (public.start_checklist_run_with_compliance('a3000000-0000-4000-8000-000000000003',
    'a2000000-0000-4000-8000-000000000001',NULL,NULL)->>'runId')::uuid;
  PERFORM public.complete_checklist_run_with_compliance(run_id,'completed');
END $$;
RESET ROLE;
DO $$
BEGIN
  IF (SELECT count(*) FROM public.compliance_obligations
      WHERE schedule_version_id = 'a5000000-0000-4000-8000-000000000002') <> 2
    OR NOT EXISTS (SELECT 1 FROM public.compliance_obligations
      WHERE schedule_version_id = 'a5000000-0000-4000-8000-000000000002'
        AND nominal_date = (now() AT TIME ZONE 'Europe/London')::date + 7 AND status = 'outstanding') THEN
    RAISE EXCEPTION 'Weekly next obligation not generated';
  END IF;
  BEGIN
    DELETE FROM public.work_centres WHERE id = 'a1000000-0000-4000-8000-000000000002';
    RAISE EXCEPTION 'Historical centre deletion was allowed';
  EXCEPTION WHEN foreign_key_violation THEN NULL; END;
  UPDATE public.machines SET work_centre_id = 'a1000000-0000-4000-8000-000000000002'
    WHERE id = 'a2000000-0000-4000-8000-000000000001';
  IF (SELECT work_centre_id FROM public.checklist_runs WHERE id = 'a4000000-0000-4000-8000-000000000003')
    IS DISTINCT FROM 'a1000000-0000-4000-8000-000000000001'::uuid THEN RAISE EXCEPTION 'Machine move rewrote history'; END IF;
END $$;
ROLLBACK;
