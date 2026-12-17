# Work-centre ownership rollout

This is a review candidate, not an automatic migration or deployment.

## Semantics

- Each template has one optional owning work centre. A template used in multiple centres needs separate templates; maintenance staff can see equipment across centres. Leaving a template unassigned preserves existing generic use but new runs report **Unknown**.
- Every insert into `checklist_runs`, including the legacy direct insert and compliance RPC, records the template's owner only when the machine's recorded centre matches and any machine-specific assignment matches. A conflicting, inaccessible or unassigned configuration is never inferred from names. Inaccessible rows fail the insert; other unresolved configurations record Unknown. The database ignores client-supplied snapshot values. The recorded centre, template and machine cannot subsequently be changed, even from Unknown.
- Existing run values are untouched, including NULLs. A restrictive foreign key prevents work-centre deletion from nulling recorded run history. Do not treat a legacy non-NULL value as independently verified historical evidence.
- The compliance ledger snapshots the matching centre when an obligation is generated, not at completion or when the machine is later moved. Catch-up obligations for dates before generation and all pre-migration obligations remain Unknown. A future obligation's snapshot reflects configuration at generation; the eventual run's creation snapshot may differ after a reassignment. Neither changes the other.
- The obligation dashboard counts the ledger, including missed checks. Maintenance tasks are a separate system and are not added as obligations. The traffic-light panel reports runs, not obligation compliance. Production history shows the user's latest 50 runs only.

The migration does not rewrite schedule generation, claiming, completion, or audit functions. It adds SELECT-only maintenance policies; it does not revoke or grant table privileges or replace existing policies. RLS policies are permissive (ORed), so existing broader policies/grants may already give greater access. If RLS is disabled, adding a policy alone does not enforce anything.

## Manual release checklist

1. Review the current live catalog and compare it with the synthetic fixture: columns and types, the single run-to-centre FK, existing trigger names/order and definitions, RLS, grants, the exact compliance function bodies, and all external/legacy writers. The provided production findings do not establish the complete live policy or grant state. Rehearse on an isolated staging copy with synthetic data; never point the tests at production.
2. Review RLS-disabled tables and broad table **and column** grants as separate security findings. Inventory role membership, views, SECURITY DEFINER functions, service keys and default privileges too. Do not blindly enable RLS or revoke permissions in this migration: doing so could break unrelated workflows. The following read-only catalog queries are a starting point for the security owner (use an authorized SQL console):

   ```sql
   SELECT n.nspname, c.relname, c.relrowsecurity, c.relforcerowsecurity
   FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
   WHERE n.nspname = 'public' AND c.relkind IN ('r','p')
   ORDER BY c.relname;

   SELECT schemaname, tablename, policyname, permissive, roles, cmd, qual, with_check
   FROM pg_policies WHERE schemaname = 'public' ORDER BY tablename, policyname;

   SELECT table_name, grantee, privilege_type FROM information_schema.role_table_grants
   WHERE table_schema = 'public' ORDER BY table_name, grantee, privilege_type;
   SELECT table_name, column_name, grantee, privilege_type FROM information_schema.role_column_grants
   WHERE table_schema = 'public' ORDER BY table_name, column_name, grantee, privilege_type;
   ```

3. Before enabling assignments, inventory each active schedule/machine/template combination and reconcile ownership with the business owner. No data backfill is performed. Confirm every selected template centre matches its machine(s); moving a machine or changing a template can cause subsequent runs to become Unknown. Existing mismatches still run but will not acquire a guessed centre. Validate any use of `user_work_centres` against the real production schema and intended authorization; this change does not invent or alter membership permissions.
4. Take a verified backup and obtain change-window and release-owner approval. Apply `supabase/work_centre_ownership.sql` manually **after** the existing compliance release migration, in a single transaction. It takes table locks and replaces the run work-centre FK; plan for lock time and inventory other dependencies first. The migration deliberately fails if its assumptions or new object names conflict.
5. Deploy the application only after migration and PostgREST schema-cache refresh. The updated application queries the new columns and is not compatible with an unmigrated database. Enable `COMPLIANCE_REPORTING_ENABLED` only through the existing approved process, with a server-only service key; the compliance report is otherwise unavailable. Neither CI nor this change deploys or enables anything.
6. On staging, run `bash supabase/tests/run-work-centre-test.sh`, `npm run test:compliance`, `npm run test:stage2`, `node --test tests/management-dashboard.test.mjs`, and `npm run build`. The Docker test uses isolated PostgreSQL with synthetic RLS and is not evidence that production policies match. Also run the existing Supabase Local `supabase/tests/run-functional-test.sh` suite and authenticated real-policy tests.
7. Smoke-test direct and RPC starts, daily and weekly generation, concurrent claims, required answers, abort/retry, completion and audit events. Verify work-centre reassignment, Unknown historical rows, denied centre deletion, maintenance cross-centre reads without additional writes, user membership restrictions, date/status filtering, and maintenance-task separation. Verify permissions, indexes, query performance and schema-cache visibility. Record the approved results before scheduling production.

## Rollback

First pause the scheduler if appropriate, revert the application to the known-good deployment and verify existing sessions and in-flight writes. Prefer a forward fix: leave the new columns, restrictive FK and immutable snapshots in place to preserve data captured since migration. The old application can continue inserting runs; the trigger still records snapshots.

If the database change itself causes an incident, a DBA must first capture the current catalog and preserve all run and obligation snapshots. With explicit approval, remove only the four new snapshot/guard triggers and SELECT policies, leaving columns and the restrictive FK intact. This stops recording new snapshots, so treat subsequent records as unverified and reconcile them separately. Restore the triggers after remediation. Do not drop snapshot columns or revert the FK to `ON DELETE SET NULL` as routine rollback. Any destructive reversal or restore needs a separately approved data-reconciliation plan covering writes since the backup.
