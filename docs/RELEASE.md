# Compliance integration release

## Status

This is a release candidate, not an approved production integration. The migration has **not** been run against the production database, and all application feature flags remain disabled. A successful local test is not production approval.

## What is included

- The compliance migration creates or upgrades the schedule, obligation, and event tables; links checklist runs to obligations; protects ledger tables with RLS; and installs service-role-only generation plus authenticated start/completion transactions.
- The generator creates idempotent London-local daily obligations on configured weekdays and seeds a weekly `previous_completion` occurrence. Successful weekly completion creates the next occurrence seven local calendar days later; it may be completed early starting the next local day.
- Checklist start creates the run with the authenticated caller's existing RLS permissions. It claims the matching outstanding occurrence and copies its due date to the run.
- Completion is owner-only except for admins/supervisors, checks each required answer and required photograph in the database, updates the run and obligation atomically, records an audit event, and classifies completion as on time or late. Repeated completion is idempotent; aborting leaves the obligation outstanding.
- Dashboard rows are validated before use. Excluded obligations do not count as required; future obligations do not lower due-to-date rates; overdue means an outstanding obligation past its due time.
- Existing photo, checklist, machine, folder, and reporting paths remain in place. The existing direct checklist write path remains available while compliance flags are off.

## Isolated validation

The SQL functional test provisions a synthetic production-shaped schema in Supabase Local and applies test-only defaults and the release migrations. Transaction tests roll back their fixtures; the concurrent-save test commits synthetic fixtures temporarily and removes them afterward.

```bash
npx supabase@2.84.2 start --exclude edge-runtime
bash supabase/tests/run-functional-test.sh
npx supabase@2.84.2 stop
```

The runner expects the local database on `127.0.0.1:54322` and `psql` on `PATH`. It never connects to or modifies the production Supabase project. Dashboard calculations run with:

```bash
npm run test:compliance
npm run build
```

The SQL suite installs the command-center activity trigger, reproduces the legacy empty-search-path failure, then checks the hotfix and runs the existing compliance tests with activity logging enabled. `supabase/hotfix_log_activity_search_path.sql` replaces the two activity function bodies without changing the trigger or checklist rules; status comparisons use text so a missing legacy `abandoned` enum value cannot break other updates. Before applying it anywhere, compare the installed function definitions, ownership, permissions and activity schema against the repository and validate in staging; apply both statements atomically. It does not change compliance feature settings.

Checklist sections advance automatically, without a feature flag, 700 ms after required answers and required photographs are saved and applicable validation passes. Sections with no required questions or photographs remain manual. Previously completed sections do not auto-advance when revisited; the final section never advances.

GitHub Actions runs those checks and the isolated database test for pull requests and pushes to `release/compliance-live`.

## Operator release checklist

Complete staging validation before any production change. The current GitHub Actions workflow is validation-only: it does not deploy or provide a production approval gate. A green run is not production approval.

### Preview environment isolation

- [ ] In Vercel, verify Development, Preview, and Production environment variables separately. Preview deployments must use a dedicated staging Supabase project and staging-only URL, anon key, service-role key, and cron secret; never reuse production credentials or data.
- [ ] Use synthetic staging data and staging-only Auth redirect URLs. Keep all `COMPLIANCE_*_ENABLED` flags unset and do not configure a scheduled generator for Preview.
- [ ] Confirm the Preview deployment cannot reach the production database or invoke a production scheduler before sharing its URL.

### GitHub Actions approval

- [ ] Confirm the `Compliance Release Validation` run is for the intended PR or release ref, and review its build, test, SQL, and isolated-database results.
- [ ] Before any production migration or deployment, obtain explicit approval from the authorized release owner and confirm the change window, backup, and rollback owner.
- [ ] If a future workflow adds a production job, require a protected GitHub Environment with named reviewers. The current workflow has no production job or Environment gate; do not treat a successful Actions run as authorization.

### Staging setup and migration order

- [ ] Create or verify a dedicated staging Supabase project with no production data. Record its project reference, confirm a recoverable staging snapshot, and compare its schema, enums, grants, RLS policies, and existing indexes with the release assumptions.
- [ ] Apply and validate migrations in this order: (1) `supabase/compliance_release_migration.sql`; (2) verify the unique `(run_id, item_id)` index and then apply `supabase/stage2_ordered_answer_saves.sql`; (3) apply `supabase/stage2_failure_comments.sql` only if that feature is part of the rollout, keeping its guard disabled until separately approved. Do not apply candidate SQL files in addition to the consolidated compliance migration.
- [ ] Treat `supabase/protect_user_roles.sql` as a separate, explicitly reviewed migration; validate its production policy and grant assumptions in staging before scheduling it.
- [ ] Keep application flags off while applying migrations. Then run the isolated SQL suite and authenticated staging smoke tests for generation, start, answer save/retry, completion, abort, permissions, and dashboard reporting. Enable only the staging flags needed for those tests.
- [ ] Do not deploy the Stage 2 application until its ordered-answer migration is present and the coordinated client cutover has been rehearsed.

### Android test matrix

Record the device model, Android version, Chrome version, build, tester, date, and result for each row. Use the oldest Android version the release claims to support, rather than assuming a minimum version.

| Target | Required checks |
| --- | --- |
| Android phone at the oldest supported version | Sign-in, checklist navigation and completion, readable layout, keyboard/touch input, and portrait/landscape. |
| Current physical Android phone | The same operator flow plus camera and gallery permissions, photo upload/preview, save retry, pending-save navigation, and TalkBack labels/focus. |
| Android tablet | Responsive layout in portrait/landscape, section navigation, completion confirmation, keyboard use, and TalkBack labels/focus. |

- [ ] Attach pass/fail results and defects for every supported target. Do not use an emulator-only photo test as evidence of physical camera behavior.

### Rollback

- [ ] Before rollout, record the last known-good Vercel deployment, staging snapshot/restore point, migration versions, active feature flags, scheduler state, and the on-call decision owner.
- [ ] For an application issue, disable the relevant `COMPLIANCE_*_ENABLED` flags and pause the generator first; redeploy the last known-good application and verify existing sessions and in-flight writes before considering database changes.
- [ ] For Stage 2 rollback, coordinate the application rollback first. Only with separate approval remove the `stage2_answer_revision` trigger and `stage2_save_checklist_answer` RPC; retain the columns and historical answers.
- [ ] Do not drop compliance tables, obligations, audit records, or historical answers as a routine rollback. Any database restore or destructive cleanup requires a separately approved recovery plan that accounts for writes made after the snapshot.
- [ ] Verify the previous operator flows, authentication, and data integrity after rollback; document any records that need reconciliation.

## Stage 2 ordered answer saves (draft)

The Stage 2 application requires `supabase/stage2_ordered_answer_saves.sql` after the compliance migration. It requires a valid unique index on `(run_id, item_id)` and existing RLS permissions for the operator to read and update the run and its answers. The migration adds revision and write identifiers and an invoker RPC; it does not change the compliance start or completion functions. The failure-comment guard in `supabase/stage2_failure_comments.sql` remains independently default-off.

Do not deploy the Stage 2 application before its ordered-save migration. Older clients that send unversioned saves to the updated API are rejected and must refresh; direct database writers and older servers can bypass revision checks. Before rollout, inventory all writers and arrange a coordinated cutover so no legacy writer can race the new client. Confirm live schema, index, grants, RLS, API behavior and migration locking in staging, including a real authenticated multi-client test. The changes are not isolated behind a save feature flag and are not approved for production.

An ambiguous save remains blocked until retry verifies the stored revision. A conflicting external write requires the operator to reload and review rather than silently overwrite it. Closing a photo upload discards its pending result; a completed storage upload may leave an unreferenced object. Browser close or reload still relies on the browser's unload confirmation.

For rollback, coordinate application rollback first, including existing browser sessions and in-flight requests. Then, if separately approved, remove the `stage2_answer_revision` trigger and `stage2_save_checklist_answer` RPC; retain the new columns and historical answers until a separately reviewed cleanup. Do not remove the compliance migration or enable production flags as part of this draft.

### Stage 2 Part 2 operator experience (draft)

The checklist run page uses a responsive section navigator and a wider operator workspace on desktop, with a horizontally scrollable section strip on smaller screens. Photo uploads are resized to a 1920px longest edge, encoded as JPEG, limited to 5MB by default, and show compression and upload progress. Uploads use the current authenticated Supabase session and existing storage policies; no database or production configuration changes are included.

## Required before any production rollout

1. Review the live Supabase catalog against the migration assumptions, especially `checklist_runs.due_date`, `checklist_answers.photo_url`, checklist status/role enums, ledger columns/constraints, and existing RLS policies. Resolve incompatible or overlapping schedule rows and duplicate active claims before applying the index. The migration deliberately rejects unsupported schedule modes.
2. Approve schedule policy and seed versioned daily/weekly schedules, machines, operating weekdays, due times, and effective dates. The system will not create schedule rows from checklist frequency.
3. Apply and rehearse the migration only in an isolated Supabase staging project, including rollback/recovery, existing-data preservation, RLS/grant review, concurrent starts, late completion, aborted runs, and the 30-day generator catch-up boundary. Existing direct `checklist_runs` writes and answer-edit policies must be reconciled so users cannot bypass the RPCs or alter completed answers; the feature flags alone do not enforce this.
4. Configure and test a private daily scheduler for `/api/internal/compliance-generate` with `CRON_SECRET`. It backfills the previous 30 local dates as well as today; longer outages require an approved manual backfill.
5. Configure Vercel with the staging Supabase URL, anon key, service-role key, and cron secret. Keep `COMPLIANCE_START_RPC_ENABLED`, `COMPLIANCE_COMPLETION_RPC_ENABLED`, `COMPLIANCE_REPORTING_ENABLED`, and `COMPLIANCE_GENERATOR_ENABLED` unset until staging smoke tests pass. Do not enable production flags as part of this PR.
6. Resolve the current production dependency audit before deployment. `npm audit --omit=dev` reports 1 critical, 7 high, and 1 moderate vulnerability; the installed Next.js 16.0.8 is affected, with Next.js 16.5.1 reported as a compatible fix. Re-run the audit after dependency upgrades.
7. Confirm the production backup, migration approval, authorized operators, feature-flag owner, monitoring/alerting, and a rollback plan before a separately approved production release.

The production dashboard requires a trusted service-role key and an authenticated admin/supervisor/quality/maintenance session. Never expose the service-role key to the browser or enable reporting without verifying production role policies.

## Administrator password resets

The login page directs users to an administrator. Administrators can set a new password in user management; the server verifies the signed-in user and checks their `public.users.role` before using the service-role API. The unused `send-credentials` endpoint was removed: it sent recovery links to a nonexistent `/reset-password` page.

Repository SQL includes historical policies allowing users to insert or update their own profiles, potentially including `role`. The current production policies and grants have not been verified. Before relying on the administrator check, review the live policies, grants, existing user roles, profile triggers, and all role-management paths. Apply `supabase/protect_user_roles.sql` separately to an isolated staging project, then verify ordinary users cannot create or promote an administrator or change another user's password, while server-side administrator resets and signup continue to work. Review compatibility and rollback before any separately approved production migration; this PR does not apply it. If production grants expose other privileged paths, restrict those as well. Until that review and migration, the application cannot guarantee that an ordinary user cannot gain administrator privileges.

Client JWTs must not delete profile rows, including their own: deletion can break account and historical-record relationships. Account deletion must use an authorized server-side service-role workflow. The role-protection trigger enforces this independently of client RLS; review its interaction with existing account-deletion workflows before applying it.
