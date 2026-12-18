# Work-centre membership privilege correction

This is a separate, manual deployment candidate; it does not depend on PR #19.
It does not change membership rows, checklist ownership, RLS or SELECT grants.
It revokes direct INSERT, UPDATE and DELETE from `anon` and `authenticated`.
That includes administrators using an ordinary authenticated client session.
An authorized DBA can administer assignments in the SQL console; the existing
`service_role` also retains its existing table privileges for trusted server-side
administration. No membership-management UI or API is added. Never expose a
service-role credential to a browser or an untrusted caller.

The tracked repository has no membership-table application writer or reader.
This does not establish that production functions, triggers, views, jobs, external
clients, or cascades do not use it. The admin user API uses a service client for
profiles, but is not a membership-management API. Equipment and checklist access
is controlled separately by their existing grants and policies.

## Required preflight and approval

- An authorized DBA must review the real membership table's ACLs, ownership,
  column grants, role memberships, policies, triggers, foreign keys, views,
  SECURITY DEFINER functions, RPCs and external writers before deployment.
  Verify service-role or DBA membership writes, including triggers and cascades,
  using the production-equivalent schema on an isolated synthetic database.
- Review protection of `users.role` and the authorization of every service-role
  entry point. Revoking client table writes does not secure an unsafe definer
  function, privileged API or compromised service key.
- Verify client equipment/checklist visibility and onboarding with the actual
  production-equivalent policies and roles. This privilege change does not itself
  alter those policies, but the live dependency graph is not in this repository.
- Capture and securely retain the original table/column ACLs, grantors and role
  memberships. Confirm the deployment role can revoke grants. Obtain DBA,
  security and release-owner approval. Existing client write integrations must
  move to a separately authorized administrative process before deployment.

The migration expects an unpartitioned table without inheritance children, RLS
disabled, direct non-grantable table-level INSERT, UPDATE and DELETE grants to
both client roles, and no direct column write grants. Direct non-grantable
TRUNCATE grants are revoked from those client roles in the same transaction.
Grantable direct TRUNCATE privileges, unexpected public/shared/inherited
privileges, or column-write grants cause the transaction to abort rather than
cascade a revoke. It checks service-role schema usage and table privileges, not
whether live triggers or external workflows will succeed. It does not change
default ACLs or protect against future grants.

For a disposable PostgreSQL instance with synthetic data only, run
`supabase/tests/membership-test-fixture.sql`, then
`supabase/tests/membership-privileges-test.sql` and
`supabase/tests/membership-privileges-guard-test.sql` with `psql -X -v
ON_ERROR_STOP=1 -f ...`. The guard test intentionally produces migration errors
and verifies that the attempted revokes rolled back. These synthetic tests do not
reproduce production's policies, triggers, role protection or external clients.

## Rollback

The rollback restores the documented direct INSERT, UPDATE and DELETE grants to
both client roles. Restore direct TRUNCATE only for roles shown to have had that
direct grant in the securely captured pre-migration ACL; never grant it to
compensate for access through PUBLIC or a shared role. **It reopens anonymous
and ordinary-user membership writes**; use only under explicit security/incident
approval. It does not reconstruct grantors, grant options or unrecorded ACLs.
Compare the captured ACLs and use an independently approved restoration plan for
any other differences. Prefer fixing the affected trusted administrative
workflow without restoring client writes.
