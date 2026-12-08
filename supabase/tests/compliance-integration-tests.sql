-- Run ONLY in disposable database after baseline + compliance-test-schema.sql.
-- All inserts rolled back, no persistent test records.
BEGIN;
DO $$
DECLARE
 t1 uuid := '11111111-1111-4111-8111-111111111111';
 t2 uuid := '22222222-2222-4222-8222-222222222222';
 m1 uuid := '33333333-3333-4333-8333-333333333333';
 m2 uuid := '44444444-4444-4444-8444-444444444444';
 s1 uuid := '55555555-5555-4555-8555-555555555555';
 a1 uuid := '66666666-6666-4666-8666-666666666666';
BEGIN
 -- Synthetic fixtures use only known required columns from the original schema.
 INSERT INTO public.machines(id,name) VALUES(m1,'TEST Press 1'),(m2,'TEST Press 2');
 INSERT INTO public.checklist_templates(id,name,type,status,json_definition) VALUES
 (t1,'TEST Daily Inspection','safety','active','{}'::jsonb),
 (t2,'TEST Weekly Inspection','safety','active','{}'::jsonb);
 INSERT INTO public.compliance_schedule_versions(id,template_id,version,frequency,anchor_date,due_local_time,effective_from)
 VALUES(s1,t1,1,'daily','2026-12-01','16:00','2026-12-01');
 INSERT INTO public.compliance_schedule_machines(id,schedule_version_id,machine_id,effective_from)
 VALUES(a1,s1,m1,'2026-12-01');
 INSERT INTO public.compliance_obligations(schedule_version_id,template_id,schedule_machine_id,machine_id,occurrence_key,nominal_date,due_at)
 VALUES(s1,t1,a1,m1,'2026-12-01','2026-12-01','2026-12-01 16:00+00');
 IF (SELECT count(*) FROM public.compliance_obligations WHERE schedule_version_id=s1) <> 1 THEN
  RAISE EXCEPTION 'Expected exactly one obligation'; END IF;
 -- Idempotent insertion must not double-count an occurrence.
 INSERT INTO public.compliance_obligations(schedule_version_id,template_id,schedule_machine_id,machine_id,occurrence_key,nominal_date,due_at)
 VALUES(s1,t1,a1,m1,'2026-12-01','2026-12-01','2026-12-01 16:00+00')
 ON CONFLICT (schedule_version_id,machine_id,occurrence_key) DO NOTHING;
 IF (SELECT count(*) FROM public.compliance_obligations WHERE schedule_version_id=s1) <> 1 THEN
  RAISE EXCEPTION 'Idempotence failed'; END IF;
 -- Invalid schedule/template combinations must be rejected.
 BEGIN
  INSERT INTO public.compliance_obligations(schedule_version_id,template_id,schedule_machine_id,machine_id,occurrence_key,nominal_date,due_at)
  VALUES(s1,t2,a1,m1,'bad-template','2026-12-02','2026-12-02 16:00+00');
  RAISE EXCEPTION 'Invalid template was accepted';
 EXCEPTION WHEN foreign_key_violation THEN NULL;
 END;
 -- Invalid machine assignment must be rejected.
 BEGIN
  INSERT INTO public.compliance_obligations(schedule_version_id,template_id,schedule_machine_id,machine_id,occurrence_key,nominal_date,due_at)
  VALUES(s1,t1,a1,m2,'bad-machine','2026-12-02','2026-12-02 16:00+00');
  RAISE EXCEPTION 'Invalid machine was accepted';
 EXCEPTION WHEN foreign_key_violation THEN NULL;
 END;
 -- Overlapping schedule versions must be rejected.
 BEGIN
  INSERT INTO public.compliance_schedule_versions(template_id,version,frequency,anchor_date,due_local_time,effective_from)
  VALUES(t1,2,'weekly','2026-12-02','16:00','2026-12-02');
  RAISE EXCEPTION 'Overlapping schedule accepted';
 EXCEPTION WHEN exclusion_violation THEN NULL;
 END;
 -- An anonymous role must not have direct write privileges.
 IF has_table_privilege('anon','public.compliance_obligations','INSERT') THEN
  RAISE EXCEPTION 'anon unexpectedly has INSERT'; END IF;
 RAISE NOTICE 'PASS: uniqueness, FK integrity, overlap protection and anon grant checks';
END $$;
ROLLBACK;
