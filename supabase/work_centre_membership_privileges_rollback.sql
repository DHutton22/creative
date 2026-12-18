-- SECURITY ROLLBACK: restores anonymous and authenticated membership writes.
-- Use only with explicit incident/security approval. This restores the known
-- direct grants, not unrecorded ACL grantors or other prior custom privileges.
BEGIN;
SET LOCAL lock_timeout = '5s';
GRANT INSERT, UPDATE, DELETE ON public.user_work_centres TO anon, authenticated;
COMMIT;
