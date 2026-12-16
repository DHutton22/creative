# Compliance dashboard

The authenticated dashboard is available at `/admin/dashboard/compliance-live` and from the admin sidebar. It reads `/api/admin/compliance-obligations`; reporting remains disabled unless `COMPLIANCE_REPORTING_ENABLED=true`. The API authorizes the user's Supabase session and profile before using a server-only service role key.

The dashboard counts persisted obligations, including checks never started. It reports total on-time and late completions, outstanding and overdue checks, and due-to-date compliance. Excluded checks do not count as required. Future due dates do not reduce due-to-date rates. Rows are validated before display and the API fails rather than silently truncating results above its reporting limit.

Machine and template identifiers are currently shown instead of names. See [RELEASE.md](RELEASE.md) for staging and production prerequisites, including schema/RLS reconciliation, schedule setup, scheduler configuration, and feature-flag approval.
