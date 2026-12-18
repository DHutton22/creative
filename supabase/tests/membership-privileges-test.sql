-- Synthetic PostgreSQL only. Run after membership-test-fixture.sql.
\set ON_ERROR_STOP on
\ir ../work_centre_membership_privileges.sql

CREATE FUNCTION pg_temp.assert_denied(statement text)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  BEGIN
    EXECUTE statement;
  EXCEPTION WHEN insufficient_privilege THEN
    RETURN;
  END;
  RAISE EXCEPTION 'Expected insufficient_privilege: %', statement;
END;
$$;

SET ROLE anon;
SELECT pg_temp.assert_denied($sql$INSERT INTO public.user_work_centres VALUES (3, 1)$sql$);
SELECT pg_temp.assert_denied($sql$UPDATE public.user_work_centres SET centre_id = 2 WHERE user_id = 1$sql$);
SELECT pg_temp.assert_denied($sql$DELETE FROM public.user_work_centres WHERE user_id = 1$sql$);
SELECT pg_temp.assert_denied($sql$TRUNCATE public.user_work_centres$sql$);
RESET ROLE;

SET ROLE authenticated;
-- Operator and administrator JWTs both use the same authenticated DB role.
SELECT set_config('request.jwt.claim.sub', 'operator', false);
SELECT pg_temp.assert_denied($sql$INSERT INTO public.user_work_centres VALUES (3, 1)$sql$);
SELECT pg_temp.assert_denied($sql$UPDATE public.user_work_centres SET centre_id = 2 WHERE user_id = 1$sql$);
SELECT pg_temp.assert_denied($sql$DELETE FROM public.user_work_centres WHERE user_id = 2$sql$);
SELECT pg_temp.assert_denied($sql$TRUNCATE public.user_work_centres$sql$);
SELECT set_config('request.jwt.claim.sub', 'maintenance', false);
DO $$
BEGIN
  IF (SELECT count(*) FROM public.work_centres) <> 2
     OR (SELECT count(*) FROM public.machines) <> 2
     OR (SELECT count(*) FROM public.checklist_templates) <> 2
     OR (SELECT count(*) FROM public.checklist_runs) <> 2 THEN
    RAISE EXCEPTION 'Synthetic maintenance cross-centre reads changed';
  END IF;
END;
$$;
SELECT set_config('request.jwt.claim.sub', 'administrator', false);
SELECT pg_temp.assert_denied($sql$UPDATE public.user_work_centres SET centre_id = 2 WHERE user_id = 1$sql$);
DO $$
BEGIN
  IF (SELECT count(*) FROM public.user_work_centres) <> 2
     OR (SELECT count(*) FROM public.work_centres) <> 2
     OR (SELECT count(*) FROM public.machines) <> 2
     OR (SELECT count(*) FROM public.checklist_templates) <> 2
     OR (SELECT count(*) FROM public.checklist_runs) <> 2 THEN
    RAISE EXCEPTION 'Synthetic cross-centre reads changed';
  END IF;
END;
$$;
RESET ROLE;

SET ROLE service_role;
INSERT INTO public.user_work_centres VALUES (3, 1);
UPDATE public.user_work_centres SET centre_id = 2 WHERE user_id = 3;
DELETE FROM public.user_work_centres WHERE user_id = 3;
RESET ROLE;

DO $$
BEGIN
  IF NOT has_table_privilege('anon', 'public.user_work_centres', 'SELECT')
     OR NOT has_table_privilege('authenticated', 'public.user_work_centres', 'SELECT') THEN
    RAISE EXCEPTION 'Migration unexpectedly removed membership SELECT';
  END IF;
  IF has_table_privilege('anon', 'public.user_work_centres', 'TRUNCATE')
     OR has_table_privilege('authenticated', 'public.user_work_centres', 'TRUNCATE') THEN
    RAISE EXCEPTION 'Client TRUNCATE remains effective after migration';
  END IF;
  IF NOT has_table_privilege('service_role', 'public.user_work_centres', 'TRUNCATE') THEN
    RAISE EXCEPTION 'Migration unexpectedly changed service_role TRUNCATE privilege';
  END IF;
END;
$$;

DO $$
BEGIN
  IF (SELECT count(*) FROM public.user_work_centres) <> 2
     OR NOT EXISTS (SELECT 1 FROM public.user_work_centres WHERE user_id = 1 AND centre_id = 1)
     OR NOT EXISTS (SELECT 1 FROM public.user_work_centres WHERE user_id = 2 AND centre_id = 2) THEN
    RAISE EXCEPTION 'Existing membership records changed';
  END IF;
END;
$$;

\ir ../work_centre_membership_privileges_rollback.sql

-- Restore only the direct TRUNCATE grants present in this synthetic baseline.
GRANT TRUNCATE ON public.user_work_centres TO anon, authenticated;
SET ROLE anon;
INSERT INTO public.user_work_centres VALUES (3, 1);
DELETE FROM public.user_work_centres WHERE user_id = 3;
RESET ROLE;
SET ROLE authenticated;
INSERT INTO public.user_work_centres VALUES (3, 1);
UPDATE public.user_work_centres SET centre_id = 2 WHERE user_id = 3;
DELETE FROM public.user_work_centres WHERE user_id = 3;
RESET ROLE;
