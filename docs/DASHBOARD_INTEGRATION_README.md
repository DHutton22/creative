# Compliance dashboard: authenticated read-only integration candidate

**Status: development-only. No production database or application change has been made.**

## Contents
- `src/app/(dashboard)/admin/dashboard/compliance-live/page.tsx`: new authenticated dashboard page, separate from the existing `compliance-preview` and `compliance-demo` mock pages.
- `src/lib/checklist-compliance/dashboard-records.ts`: maps API obligation rows to dashboard rows and calculates due-to-date compliance.
- `src/lib/checklist-compliance/dashboard-records.test.ts`: three passing pure TypeScript tests.

## Security and current behavior
- This page deliberately uses the existing protected `(dashboard)` layout. **Do not add `/admin/dashboard/compliance-live` to `MOCK_PREVIEW_PATHS` in middleware or layout.**
- It calls the existing `/api/admin/compliance-obligations` route with same-origin cookies and `cache: no-store`.
- When the API is disabled (HTTP 503), it displays **Compliance database connection not enabled**, not fabricated compliance figures.
- It distinguishes 401/403 from 500 and network errors.
- It is read-only. No API writes, checklist status changes or database credentials are added.
- Keep `COMPLIANCE_TEST_API_ENABLED` and `COMPLIANCE_COMPLETION_RPC_ENABLED` unset. No production Supabase access.

## Important API contract gap
The existing read-only API scaffold returns obligation identifiers, due dates and statuses, but does **not** currently join template names, machine names, work-centre names or frequency. The dashboard therefore falls back to IDs and `Unassigned`/`Not supplied` until the protected API is extended using approved joins. It must not infer or fabricate these values.

The current API limits results to 500 rows. Dashboard totals reflect only returned rows and are **not suitable for factory-wide compliance reporting** until paginated or aggregated server-side. The page clearly labels this limitation.

## Installation
1. Work on `development` only. Add the three files at their exact paths; do not replace the working `compliance-preview/page.tsx` or `compliance-demo/page.tsx`.
2. Do not edit `middleware.ts`, dashboard layout or existing checklist API routes.
3. Commit and check the separate Vercel development build. The full Next.js build has not been run during package preparation.
4. The protected route is `/admin/dashboard/compliance-live`. If the development deployment lacks Supabase, it may redirect before loading; **do not bypass authentication**. If the page loads while the API is disabled, the correct result is the unavailable state.
5. Add `dashboard-records.ts` and `dashboard-records.test.ts` to the existing test compilation list if desired. The three pure calculation tests passed locally.

## Remaining release gates
1. Approved database migration and durable obligation generation.
2. Signed-session authorization and atomic completion linking through the existing operator workflow.
3. Protected API joins, pagination/aggregation, verified RLS and server-side authorization.
4. Validate real data against expected checklist requirements, then controlled production release.

**This package is a real-data dashboard integration candidate, not a working production dashboard.**
