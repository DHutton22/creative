-- Run only against an isolated test database after protect_user_roles.sql.
BEGIN;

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
SET LOCAL ROLE authenticated;
INSERT INTO public.users (id, role, name)
VALUES ('00000000-0000-0000-0000-000000000001', 'operator', 'Operator');
SELECT pg_temp.assert_denied(
  $$UPDATE public.users SET role = 'admin' WHERE id = '00000000-0000-0000-0000-000000000001'$$
);
SELECT pg_temp.assert_denied(
  $$INSERT INTO public.users (id, role, name) VALUES ('00000000-0000-0000-0000-000000000002', 'admin', 'Forged administrator')$$
);
SELECT pg_temp.assert_denied(
  $$UPDATE public.users SET id = '00000000-0000-0000-0000-000000000003' WHERE id = '00000000-0000-0000-0000-000000000001'$$
);
UPDATE public.users SET name = 'Updated operator'
WHERE id = '00000000-0000-0000-0000-000000000001';

RESET ROLE;
SELECT set_config('request.jwt.claim.role', 'anon', true);
SET LOCAL ROLE anon;
SELECT pg_temp.assert_denied(
  $$INSERT INTO public.users (id, role, name) VALUES ('00000000-0000-0000-0000-000000000002', 'admin', 'Forged administrator')$$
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
