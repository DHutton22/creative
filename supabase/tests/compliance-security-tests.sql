-- TEST-ONLY: run after compliance-baseline-test-only.sql and compliance-test-schema.sql
-- in an isolated Supabase Local database. No production connections.
-- Verifies fail-closed privileges and RLS for browser roles.
BEGIN;
DO $$
DECLARE
  tbl text;
  role_name text;
  op text;
BEGIN
  FOREACH tbl IN ARRAY ARRAY[
    'public.compliance_schedule_versions',
    'public.compliance_schedule_machines',
    'public.compliance_obligations'
  ] LOOP
    FOREACH role_name IN ARRAY ARRAY['anon','authenticated'] LOOP
      FOREACH op IN ARRAY ARRAY['SELECT','INSERT','UPDATE','DELETE'] LOOP
        IF has_table_privilege(role_name, tbl, op) THEN
          RAISE EXCEPTION 'Unexpected % grant on % to %', op, tbl, role_name;
        END IF;
      END LOOP;
    END LOOP;
  END LOOP;
  RAISE NOTICE 'PASS: no browser-role table grants on compliance tables';
END $$;

DO $$
DECLARE
  missing int;
BEGIN
  SELECT count(*) INTO missing
  FROM (VALUES
    ('public','compliance_schedule_versions'),
    ('public','compliance_schedule_machines'),
    ('public','compliance_obligations')
  ) AS wanted(schema_name,table_name)
  LEFT JOIN pg_class c ON c.relname = wanted.table_name
  LEFT JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = wanted.schema_name
  WHERE c.oid IS NULL OR n.oid IS NULL OR NOT c.relrowsecurity;
  IF missing > 0 THEN RAISE EXCEPTION 'RLS not enabled on % compliance tables', missing; END IF;
  RAISE NOTICE 'PASS: RLS enabled on compliance tables';
END $$;
ROLLBACK;
