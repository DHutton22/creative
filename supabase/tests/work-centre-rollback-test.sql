\set ON_ERROR_STOP on
BEGIN;
DO $$
DECLARE centre uuid := 'a1000000-0000-4000-8000-000000000001';
BEGIN
  IF (SELECT work_centre_id FROM public.checklist_runs WHERE id = 'a4000000-0000-4000-8000-000000000010') IS DISTINCT FROM centre
     OR (SELECT work_centre_id FROM public.compliance_obligations WHERE id = 'a7000000-0000-4000-8000-000000000010') IS DISTINCT FROM centre THEN
    RAISE EXCEPTION 'Rollback changed existing snapshots';
  END IF;
  INSERT INTO public.checklist_runs(id,template_id,machine_id,user_id,status,started_at,work_centre_id)
  VALUES ('a4000000-0000-4000-8000-000000000011','a3000000-0000-4000-8000-000000000001',
    'a2000000-0000-4000-8000-000000000001','a0000000-0000-4000-8000-000000000001','in_progress',now(),centre);
  INSERT INTO public.compliance_obligations(id,schedule_version_id,template_id,schedule_machine_id,machine_id,occurrence_key,nominal_date,due_at,work_centre_id)
  VALUES ('a7000000-0000-4000-8000-000000000011','a5000000-0000-4000-8000-000000000010',
    'a3000000-0000-4000-8000-000000000001','a6000000-0000-4000-8000-000000000010',
    'a2000000-0000-4000-8000-000000000001','rollback-new',current_date+2,now(),centre);
  IF (SELECT work_centre_id FROM public.checklist_runs WHERE id = 'a4000000-0000-4000-8000-000000000011') IS NOT NULL
     OR (SELECT work_centre_id FROM public.compliance_obligations WHERE id = 'a7000000-0000-4000-8000-000000000011') IS NOT NULL THEN
    RAISE EXCEPTION 'Rollback accepted a supplied snapshot';
  END IF;
  BEGIN
    UPDATE public.checklist_runs SET work_centre_id = NULL WHERE id = 'a4000000-0000-4000-8000-000000000010';
    RAISE EXCEPTION 'Rollback allowed a snapshot change';
  EXCEPTION WHEN check_violation THEN NULL; END;
  BEGIN
    DELETE FROM public.compliance_obligations WHERE id = 'a7000000-0000-4000-8000-000000000010';
    RAISE EXCEPTION 'Rollback allowed history deletion';
  EXCEPTION WHEN check_violation THEN NULL; END;
END $$;
ROLLBACK;
