# Persistent compliance integration: development-only package

**Status:** Read-only integration scaffold, not an end-to-end production release.

## Included
- `src/lib/checklist-compliance/persistent-obligations.ts`: validates persisted rows and computes due-to-date compliance. Does not access a database.
- `src/lib/checklist-compliance/persistent-obligations.test.ts`: 3 synthetic tests (passed locally).
- `src/app/api/admin/compliance-obligations/route.ts`: read-only, role-checked Next.js endpoint for a separately configured test database. Uses an authenticated Supabase session before privileged database reads. Does not create, edit or link obligations.

## Critical safeguards
- API is disabled unless `COMPLIANCE_TEST_API_ENABLED=true` and `VERCEL_ENV` is not `production`.
- **Do not enable it in Vercel yet.** The development Vercel project currently has no Supabase credentials. The GitHub Actions Supabase Local stack is ephemeral and cannot automatically serve the deployed Vercel app.
- No production credentials, data, schema or deployments are included.
- The SQL prototype in the earlier package is not an approved production migration.
- This package does **not** modify the existing mock compliance page, checklist run API, folder manager, middleware or dashboard layout.

## Installation
1. On GitHub `development`, upload the three files to their exact paths, preserving the existing application files.
2. Review `src/lib/supabase/server.ts` to ensure it exports an async `createClient` and verify user role lookup works in the actual test environment.
3. Build in the separate Vercel development project. The route should compile without secrets because Supabase admin client creation is deferred until a request.
4. Add `persistent-obligations.ts` and `persistent-obligations.test.ts` to your existing TypeScript test compilation list, or run equivalent isolated tests.
5. Keep `COMPLIANCE_TEST_API_ENABLED` unset. A GET should return HTTP 503 until an isolated, persistent development Supabase database is explicitly available and authorised.

## Remaining before a database-backed dashboard can work
1. Create/approve a canonical, data-free Supabase schema baseline. The earlier test fixture is deliberately simplified and does not reproduce production RLS.
2. Stand up a **persistent, isolated** test data service accessible to the development deployment. GitHub Actions' temporary Supabase Local service is not reachable after its job finishes.
3. Apply a reviewed migration to that isolated service, seed synthetic users, schedules, machines and obligations, and test role-specific API behavior.
4. Implement a trusted, idempotent obligation generator and transactional completion-linking flow. Test concurrency, historical preservation, exclusions and audit trails.
5. Connect a new authenticated dashboard route to the read-only endpoint, then validate metrics against the persistent ledger. Do not reuse the unauthenticated mock preview route for real data.
6. Prepare a separate production migration and release only after integration and rollback tests.

**What is actually tested:** the pure calculation module compiles and its 3 tests pass. No Next.js build or runtime API/Supabase integration has been executed in this package.
