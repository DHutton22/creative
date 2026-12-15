-- Run only against an isolated test database after protect_user_roles.sql.
\set ON_ERROR_STOP on
BEGIN;

-- Deliberately permissive test policies ensure denials come from the trigger,
-- not from a missing policy in the production-shaped fixture.
GRANT SELECT, INSERT, UPDATE, DELETE ON public.users TO anon, authenticated, service_role;
CREATE POLICY role_test_clients ON public.users
  FOR ALL TO anon, authenticated USING (true) WITH CHECK (true);

INSERT INTO auth.users (id, instance_id, aud, role, email, encrypted_password, created_at, updated_at)
VALUES
  ('00000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'operator@example.invalid', '', now(), now()),
  ('00000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'other@example.invalid', '', now(), now()),
  ('00000000-0000-0000-0000-000000000003', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'third@example.invalid', '', now(), now());

\if :{?test_without_trigger}
DROP TRIGGER protect_user_roles ON public.users;
\endif

CREATE OR REPLACE FUNCTION pg_temp.assert_denied(statement text)
RETURNS void
LANGUAGE plpgsql
AS $$
BEGIN
  BEGIN
    EXECUTE statement;
  EXCEPTION WHEN insufficient_privilege THEN
    RETURN;
  END;
  RAISE EXCEPTION 'Expected permission denied: %', statement;
END;
$$;

SELECT set_config('request.jwt.claim.role', 'authenticated', true);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', true);
SET LOCAL ROLE authenticated;
INSERT INTO public.users (id, email, role, name, created_at, updated_at)
VALUES ('00000000-0000-0000-0000-000000000001', 'operator@example.invalid', 'operator', 'Operator', now(), now());
SELECT pg_temp.assert_denied(
  $$UPDATE public.users SET role = 'admin' WHERE id = '00000000-0000-0000-0000-000000000001'$$
);
SELECT pg_temp.assert_denied(
  $$INSERT INTO public.users (id, email, role, name, created_at, updated_at) VALUES ('00000000-0000-0000-0000-000000000002', 'other@example.invalid', 'admin', 'Forged administrator', now(), now())$$
);
SELECT pg_temp.assert_denied(
  $$UPDATE public.users SET id = '00000000-0000-0000-0000-000000000003' WHERE id = '00000000-0000-0000-0000-000000000001'$$
);
SELECT pg_temp.assert_denied(
  $$DELETE FROM public.users WHERE id = '00000000-0000-0000-0000-000000000001'$$
);
UPDATE public.users SET name = 'Updated operator'
WHERE id = '00000000-0000-0000-0000-000000000001';

RESET ROLE;
SELECT set_config('request.jwt.claim.role', 'anon', true);
SET LOCAL ROLE anon;
SELECT pg_temp.assert_denied(
  $$INSERT INTO public.users (id, email, role, name, created_at, updated_at) VALUES ('00000000-0000-0000-0000-000000000002', 'other@example.invalid', 'admin', 'Forged administrator', now(), now())$$
);

RESET ROLE;
SELECT set_config('request.jwt.claim.role', 'service_role', true);
SET LOCAL ROLE service_role;
UPDATE public.users SET role = 'admin'
WHERE id = '00000000-0000-0000-0000-000000000001';
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.users
    WHERE id = '00000000-0000-0000-0000-000000000001'
      AND role = 'admin'
      AND name = 'Updated operator'
  ) THEN
    RAISE EXCEPTION 'Service-role promotion or normal profile update failed';
  END IF;
END;
$$;

RESET ROLE;
ROLLBACK;
