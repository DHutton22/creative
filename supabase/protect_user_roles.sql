-- Review existing users policies, grants and profile triggers before applying.
-- Apply separately to staging first; do not run against production without approval.
BEGIN;

CREATE OR REPLACE FUNCTION public.protect_user_roles()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  -- Client JWTs must not be able to manufacture the administrator role that
  -- authorizes privileged API operations. Server-side service-role writes
  -- continue to manage accounts.
  IF auth.role() IN ('anon', 'authenticated') THEN
    IF TG_OP = 'DELETE' THEN
      RAISE EXCEPTION 'Client requests cannot delete profiles'
        USING ERRCODE = '42501';
    ELSIF TG_OP = 'INSERT' AND NEW.role::text IS DISTINCT FROM 'operator' THEN
      RAISE EXCEPTION 'Client-created profiles must have the operator role'
        USING ERRCODE = '42501';
    ELSIF TG_OP = 'UPDATE' AND (
      NEW.role IS DISTINCT FROM OLD.role OR NEW.id IS DISTINCT FROM OLD.id
    ) THEN
      RAISE EXCEPTION 'Client requests cannot change profile identity or role'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  IF TG_OP = 'DELETE' THEN
    RETURN OLD;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS protect_user_roles ON public.users;
CREATE TRIGGER protect_user_roles
  BEFORE INSERT OR UPDATE OR DELETE ON public.users
  FOR EACH ROW EXECUTE FUNCTION public.protect_user_roles();

COMMIT;
