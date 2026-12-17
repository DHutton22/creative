# Work-centre ownership rollout

This is a review candidate, not an automatic migration or deployment.

## Semantics

- Each template has one optional owning work centre. A template used in multiple centres needs separate templates; maintenance staff can see equipment across centres. Leaving a template unassigned preserves existing generic use but new runs report **Unknown**.
- Every insert into `checklist_runs`, including the legacy direct insert and compliance RPC, records the template's owner only when the machine's recorded centre matches and any machine-specific assignment matches. A conflicting, inaccessible or unassigned configuration is never inferred from names. Inaccessible rows fail the insert; other unresolved configurations record Unknown. The database ignores client-supplied snapshot values. The recorded centre, template and machine cannot subsequently be changed, even from Unknown.
- Existing run values are untouched, including NULLs. A restrictive foreign key prevents work-centre deletion from nulling recorded run history. DELETE and TRUNCATE guards also protect runs and obligations from existing broad grants. Do not treat a legacy non-NULL value as independently verified historical evidence.
- Deletion guards apply to all runs and obligations, including in-progress runs and service-role operations. Inventory retention, cleanup, imports, and data-subject workflows before approval; any exceptional removal requires an independently approved procedure, not an ordinary application grant.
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
4. Take a verified backup and obtain change-window and release-owner approval. Check for orphaned run centre IDs with a read-only anti-join, and verify the existing FK is validated and references `work_centres(id)`. Apply `supabase/work_centre_ownership.sql` manually **after** the existing compliance release migration, in a single transaction. It replaces that FK, requires exclusive DDL locks and fails after a five-second lock wait; rehearse with production-scale synthetic data and monitor and retry only under an approved change window. It avoids adding blocking index builds and adds the replacement FK as `NOT VALID`: PostgreSQL still enforces new writes and work-centre deletions, but old rows require validation. The migration deliberately fails if its assumptions or new object names conflict.
5. In separate DBA-controlled transactions after migration, validate each new FK with `ALTER TABLE public.checklist_runs VALIDATE CONSTRAINT checklist_runs_work_centre_snapshot_fkey`, `ALTER TABLE public.checklist_templates VALIDATE CONSTRAINT checklist_templates_work_centre_fkey`, and `ALTER TABLE public.compliance_obligations VALIDATE CONSTRAINT compliance_obligations_work_centre_fkey`. Plan and monitor the scans and lock waits; a failure blocks release and must be investigated without deleting historical records. If production-scale query plans warrant indexes, plan and build them concurrently outside the migration transaction.
6. Deploy the application only after migration, FK validation and PostgREST schema-cache refresh. The updated application queries the new columns and is not compatible with an unmigrated database. Enable `COMPLIANCE_REPORTING_ENABLED` only through the existing approved process, with a server-only service key; the compliance report is otherwise unavailable. Neither CI nor this change deploys or enables anything.
7. On staging, run `bash supabase/tests/run-work-centre-test.sh`, `npm run test:compliance`, `npm run test:stage2`, `node --test tests/management-dashboard.test.mjs`, and `npm run build`. The Docker test uses isolated PostgreSQL with synthetic RLS and is not evidence that production policies match. Also run the existing Supabase Local `supabase/tests/run-functional-test.sh` suite and authenticated real-policy tests.
8. Smoke-test direct and RPC starts, daily and weekly generation, concurrent claims, required answers, abort/retry, completion and audit events. Verify work-centre reassignment, Unknown historical rows, denied centre deletion, maintenance cross-centre reads without additional writes, user membership restrictions, date/status filtering, and maintenance-task separation. Inspect policies and views on other tables that reference machines or work centres: the extra maintenance SELECT policies can indirectly expand their visibility. Verify permissions, indexes, query performance and schema-cache visibility. Record the approved results before scheduling production.

## Rollback

First pause the scheduler if appropriate, revert the application to the known-good deployment and verify existing sessions and in-flight writes. Prefer a forward fix: leave the new columns, restrictive FK and immutable snapshots in place to preserve data captured since migration. The old application can continue inserting runs; the trigger still records snapshots.

If snapshot insertion itself causes an incident, pause affected writers first. A DBA must capture the catalog and preserve snapshots, then, with approval, run `supabase/work_centre_ownership_rollback.sql` manually in a single transaction. It retains existing snapshots, DELETE/TRUNCATE guards and restrictive FKs, and forces subsequent run and obligation ownership to Unknown even when supplied by a client. Reconcile those records separately. Restoring snapshot insertion requires a separately rehearsed transaction that removes the rollback triggers and recreates the original insert/guard triggers; do not rerun the original migration. Remove the added maintenance SELECT policies only if required by the incident. Do not drop snapshot columns, disable history guards, or revert the FK to `ON DELETE SET NULL` as routine rollback. Any destructive reversal or restore needs a separately approved data-reconciliation plan covering writes since the backup.
