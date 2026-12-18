-- SECURITY ROLLBACK: restores anonymous and authenticated membership writes.
-- Use only with explicit incident/security approval. This restores the known
-- direct grants, not unrecorded ACL grantors or other prior custom privileges.
-- Before rollback, inspect the securely captured pre-migration ACL. Restore
-- direct TRUNCATE only to roles that had that direct grant before migration;
-- do not grant it if the original access came only through PUBLIC or another
-- shared role. Never revoke from PUBLIC/shared roles to make this rollback fit.
BEGIN;
SET LOCAL lock_timeout = '5s';
GRANT INSERT, UPDATE, DELETE ON public.user_work_centres TO anon, authenticated;
-- Add only the captured direct TRUNCATE grant(s), if any, for example:
-- GRANT TRUNCATE ON public.user_work_centres TO authenticated;
COMMIT;
