-- ISOLATED TEST ONLY. Run after the synthetic baseline, prototype schema and
-- compliance-role-policies-test-only.sql. Transaction rolled back.
BEGIN;
INSERT INTO public.compliance_test_role_map(user_id,app_role) VALUES
 ('10000000-0000-4000-8000-000000000001','admin'),
 ('10000000-0000-4000-8000-000000000002','supervisor'),
 ('10000000-0000-4000-8000-000000000003','operator'),
 ('10000000-0000-4000-8000-000000000004','quality'),
 ('10000000-0000-4000-8000-000000000005','maintenance');
-- Fixtures inserted by privileged test setup, never a browser client.
INSERT INTO public.machines(id,name) VALUES ('20000000-0000-4000-8000-000000000001','Synthetic Press');
INSERT INTO public.checklist_templates(id,name,type,status,json_definition) VALUES
 ('30000000-0000-4000-8000-000000000001','Synthetic Daily Check','safety','active','{}');
INSERT INTO public.compliance_schedule_versions(id,template_id,version,frequency,anchor_date,due_local_time,effective_from)
VALUES('40000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001',1,'daily','2026-12-01','16:00','2026-12-01');
INSERT INTO public.compliance_schedule_machines(id,schedule_version_id,machine_id,effective_from)
VALUES('50000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','2026-12-01');
INSERT INTO public.compliance_obligations(schedule_version_id,template_id,schedule_machine_id,machine_id,occurrence_key,nominal_date,due_at)
VALUES('40000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','50000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','synthetic-2026-12-01','2026-12-01','2026-12-01T16:00:00Z');

-- Switch to authenticated PostgREST-like database role with synthetic JWT sub.
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',true);
DO $$ BEGIN
 IF (SELECT public.compliance_test_role()) <> 'admin' THEN RAISE EXCEPTION 'admin lookup failed'; END IF;
 IF (SELECT count(*) FROM public.compliance_obligations) <> 1 THEN RAISE EXCEPTION 'admin cannot read'; END IF;
END $$;
UPDATE public.compliance_schedule_versions SET due_local_time='15:30' WHERE id='40000000-0000-4000-8000-000000000001';
DO $$ BEGIN
 IF (SELECT due_local_time FROM public.compliance_schedule_versions WHERE id='40000000-0000-4000-8000-000000000001') <> TIME '15:30' THEN RAISE EXCEPTION 'admin update failed'; END IF;
END $$;

SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',true);
DO $$ BEGIN
 IF (SELECT count(*) FROM public.compliance_schedule_versions) <> 1 THEN RAISE EXCEPTION 'supervisor cannot read'; END IF;
END $$;
UPDATE public.compliance_schedule_versions SET due_local_time='16:00' WHERE id='40000000-0000-4000-8000-000000000001';

SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000004',true);
DO $$ BEGIN
 IF (SELECT count(*) FROM public.compliance_obligations) <> 1 THEN RAISE EXCEPTION 'quality cannot read'; END IF;
 IF (SELECT count(*) FROM public.compliance_schedule_versions) <> 1 THEN RAISE EXCEPTION 'quality cannot read schedules'; END IF;
END $$;

SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000005',true);
DO $$ BEGIN
 IF (SELECT count(*) FROM public.compliance_obligations) <> 1 THEN RAISE EXCEPTION 'maintenance cannot read'; END IF;
 IF (SELECT count(*) FROM public.compliance_schedule_versions) <> 1 THEN RAISE EXCEPTION 'maintenance cannot read schedules'; END IF;
END $$;

SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000003',true);
DO $$ BEGIN
 IF (SELECT count(*) FROM public.compliance_obligations) <> 0 THEN RAISE EXCEPTION 'operator read unexpectedly allowed'; END IF;
 IF (SELECT count(*) FROM public.compliance_schedule_versions) <> 0 THEN RAISE EXCEPTION 'operator schedule read unexpectedly allowed'; END IF;
 IF has_table_privilege('authenticated','public.compliance_obligations','UPDATE') THEN RAISE EXCEPTION 'authenticated can modify obligations'; END IF;
END $$;

-- Negative operator INSERT: only an RLS rejection is acceptable.
DO $$
DECLARE rejected boolean := false;
BEGIN
 BEGIN
  INSERT INTO public.compliance_schedule_versions(template_id,version,frequency,anchor_date,due_local_time,effective_from)
  VALUES('30000000-0000-4000-8000-000000000001',2,'weekly','2027-01-01','16:00','2027-01-01');
 EXCEPTION WHEN insufficient_privilege THEN rejected := true;
 END;
 IF NOT rejected THEN RAISE EXCEPTION 'operator insert unexpectedly allowed'; END IF;
END $$;
RESET ROLE;
ROLLBACK;
