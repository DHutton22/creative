# Compliance database integration: isolated test package

**Status: Development test package, not production-ready.** No production Supabase access, credentials, SQL execution or Vercel deployment is included.

## What is in this package

| File | Purpose |
|---|---|
| `supabase/tests/compliance-baseline-test-only.sql` | Minimal synthetic fixture based on the original repository's schema shape. Not a faithful production schema. |
| `supabase/tests/compliance-test-schema.sql` | Executable **test-only** daily/weekly schedule, applicability and obligation tables with composite FKs, overlap exclusion constraints, uniqueness, RLS enabled and no client grants. |
| `supabase/tests/compliance-integration-tests.sql` | Transaction-rolled-back tests of uniqueness, invalid machine/template references, overlapping schedule versions and anonymous write privilege. |
| `.github/workflows/compliance-integration-isolated.yml` | Creates an isolated Supabase Local stack in a temporary directory and runs the three SQL files, without replaying repository migrations. |
| `src/lib/checklist-compliance/compliance-data-adapter.ts` | Read-only mapping of persisted obligation rows to dashboard-compatible fields and due-to-date metrics. |
| `src/lib/checklist-compliance/compliance-data-adapter.test.ts` | Pure TypeScript tests; 3 passed in isolated execution. |

## Installation

1. Work on the **`development`** branch only. Upload these files to the exact paths in the ZIP. Do not overwrite existing files of the same names without comparing first.
2. Review the workflow: it uses a temporary Supabase Local directory, `supabase/config.toml`, and local database port `54322`. Do **not** add production secrets.
3. Commit to `development`. GitHub Actions should run `Compliance Integration - Isolated` for SQL/workflow changes. Check its actual logs. **The SQL workflow has not been executed as part of preparing this package.**
4. The TypeScript adapter tests can be included in your existing checklist test workflow; compile and run them with the same test runner as the existing `*.test.ts` files.
5. If any step fails, do not apply the test schema to production. Inspect the first error and adjust the isolated fixture or test configuration.

## Test limitations and blockers

- The test baseline deliberately contains only required table/column shapes, not the canonical production schema. The real Supabase application has additional columns, enums, policies, triggers and grants. **A green test is not proof of production compatibility.**
- These SQL tests do **not** verify real authenticated administrator/supervisor/operator behavior, Supabase Auth user provisioning, the run-completion API, atomic completion linking, audit events, or service-role access. Those require a production-compatible data-free baseline and application-level integration tests.
- No actual run-linking mutation or production data API is included. Do not present the synthetic dashboard as live compliance.
- `compliance-test-schema.sql` is a prototype with `compliance_*` names to avoid confusion with the broader seven-frequency review-only design. It is **not** an approved migration for the real application.
- Current package scope is daily and weekly obligations only. The seven-frequency scheduling engine remains on development, separately tested.
- The SQL integration test uses original `json_definition` column from the initial-install script. Production column shape differs. This is intentional evidence that the fixture is not a production clone.

## Next release gates

1. Obtain/review a canonical data-free Supabase baseline with real grants, RLS, triggers and enum definitions.
2. Test role-specific operations with synthetic Auth users and ensure unauthorised writes fail.
3. Add an idempotent server-only obligation generator and transactional completion-linking path; test concurrency.
4. Replace the demo's synthetic data path with an authenticated, read-only API using the persisted obligation adapter.
5. Confirm historical preservation and fresh backup, then stage a separate production migration and release.

**Do not run the SQL files manually against your production Supabase project.**
