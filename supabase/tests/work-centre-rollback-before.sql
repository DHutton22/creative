-- Synthetic fixtures used only in the disposable test database.
UPDATE public.checklist_templates SET work_centre_id = 'a1000000-0000-4000-8000-000000000001'
WHERE id = 'a3000000-0000-4000-8000-000000000001';
INSERT INTO public.checklist_runs(id,template_id,machine_id,user_id,status,started_at)
VALUES ('a4000000-0000-4000-8000-000000000010','a3000000-0000-4000-8000-000000000001',
  'a2000000-0000-4000-8000-000000000001','a0000000-0000-4000-8000-000000000001','in_progress',now());
INSERT INTO public.compliance_schedule_versions(id,template_id,version,frequency,anchor_date,due_local_time,effective_from)
VALUES ('a5000000-0000-4000-8000-000000000010','a3000000-0000-4000-8000-000000000001',1,'daily',
  current_date,'23:59',current_date);
INSERT INTO public.compliance_schedule_machines(id,schedule_version_id,machine_id,effective_from)
VALUES ('a6000000-0000-4000-8000-000000000010','a5000000-0000-4000-8000-000000000010',
  'a2000000-0000-4000-8000-000000000001',current_date);
INSERT INTO public.compliance_obligations(id,schedule_version_id,template_id,schedule_machine_id,machine_id,occurrence_key,nominal_date,due_at)
VALUES ('a7000000-0000-4000-8000-000000000010','a5000000-0000-4000-8000-000000000010',
  'a3000000-0000-4000-8000-000000000001','a6000000-0000-4000-8000-000000000010',
  'a2000000-0000-4000-8000-000000000001','rollback-existing',current_date+1,now());
