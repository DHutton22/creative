-- Synthetic PostgreSQL only. Expected migration errors are followed by
-- assertions that its transaction rolled back the client grants.
\set ON_ERROR_STOP on
CREATE FUNCTION pg_temp.assert_baseline()
RETURNS void LANGUAGE plpgsql AS $$
DECLARE client text;
BEGIN
  FOREACH client IN ARRAY ARRAY['anon', 'authenticated'] LOOP
    IF NOT has_table_privilege(client, 'public.user_work_centres', 'INSERT')
       OR NOT has_table_privilege(client, 'public.user_work_centres', 'UPDATE')
       OR NOT has_table_privilege(client, 'public.user_work_centres', 'DELETE')
       OR NOT has_table_privilege(client, 'public.user_work_centres', 'TRUNCATE') THEN
      RAISE EXCEPTION 'Migration did not roll back client grants for %', client;
    END IF;
  END LOOP;
END;
$$;

GRANT INSERT ON public.user_work_centres TO PUBLIC;
\set ON_ERROR_STOP off
\ir ../work_centre_membership_privileges.sql
\set ON_ERROR_STOP on
SELECT pg_temp.assert_baseline();
REVOKE INSERT ON public.user_work_centres FROM PUBLIC;

GRANT TRUNCATE ON public.user_work_centres TO PUBLIC;
\set ON_ERROR_STOP off
\ir ../work_centre_membership_privileges.sql
\set ON_ERROR_STOP on
SELECT pg_temp.assert_baseline();
REVOKE TRUNCATE ON public.user_work_centres FROM PUBLIC;

CREATE ROLE membership_test_writer NOLOGIN;
GRANT INSERT ON public.user_work_centres TO membership_test_writer;
GRANT TRUNCATE ON public.user_work_centres TO membership_test_writer;
ALTER ROLE authenticated NOINHERIT;
GRANT membership_test_writer TO authenticated;
\set ON_ERROR_STOP off
\ir ../work_centre_membership_privileges.sql
\set ON_ERROR_STOP on
SELECT pg_temp.assert_baseline();
REVOKE membership_test_writer FROM authenticated;
ALTER ROLE authenticated INHERIT;
REVOKE INSERT ON public.user_work_centres FROM membership_test_writer;
REVOKE TRUNCATE ON public.user_work_centres FROM membership_test_writer;
DROP ROLE membership_test_writer;

GRANT TRUNCATE ON public.user_work_centres TO anon WITH GRANT OPTION;
\set ON_ERROR_STOP off
\ir ../work_centre_membership_privileges.sql
\set ON_ERROR_STOP on
SELECT pg_temp.assert_baseline();
REVOKE TRUNCATE ON public.user_work_centres FROM anon CASCADE;
GRANT TRUNCATE ON public.user_work_centres TO anon;

GRANT INSERT (user_id) ON public.user_work_centres TO anon;
\set ON_ERROR_STOP off
\ir ../work_centre_membership_privileges.sql
\set ON_ERROR_STOP on
SELECT pg_temp.assert_baseline();
REVOKE INSERT (user_id) ON public.user_work_centres FROM anon;
