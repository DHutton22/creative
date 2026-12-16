# Persistent compliance integration

The read-only compliance dashboard is backed by `compliance_obligations`; its API requires a valid Supabase session and an admin, supervisor, quality, or maintenance profile before making a service-role read. The service key is only used server-side. The pure row validator and dashboard calculations are covered by `npm run test:compliance`.

The database contract and isolated functional test are in `supabase/compliance_release_migration.sql` and `supabase/tests/`. They cover schedule generation, caller authorization, required answers and photos, transactional completion linking, audit records, retries, and weekly recurrence. The normal checklist and photo-writing paths are retained.

Compliance remains disabled until deployment prerequisites are completed. Do not configure production feature flags or run the migration against production from this release branch. Follow [the release checklist](RELEASE.md) for staging validation, secret/scheduler setup, data-shape review, and remaining production approvals.
