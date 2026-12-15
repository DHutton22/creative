# Compliance dashboard

The authenticated dashboard is available at `/admin/dashboard/compliance-live` and from the admin sidebar. It reads `/api/admin/compliance-obligations`; reporting remains disabled unless `COMPLIANCE_REPORTING_ENABLED=true`. The API authorizes the user's Supabase session and profile before using a server-only service role key.

The dashboard counts persisted obligations, including checks never started. It reports total on-time and late completions, outstanding, overdue and missed checks, and due-to-date compliance. A missed check is an overdue outstanding obligation with no associated run; overdue includes missed checks. Excluded checks do not count as required. Future due dates do not reduce due-to-date rates; resolved checks remain required. An empty due-to-date denominator is displayed as a dash.

Filters, trend and comparison panels, and obligation details use the same selected London-calendar date range and filters. Machine, work-centre and template names are resolved from current records; work-centre changes do not preserve historical assignments. Completed obligations link to their checklist record. Date ranges are limited to 366 days and results to fewer than 50,000 obligations; the API fails explicitly rather than silently truncating. Detail rows are paginated in the browser. The service key remains server-only and reporting stays behind the existing disabled-by-default flag.

See [RELEASE.md](RELEASE.md) for staging and production prerequisites, including schema/RLS reconciliation, schedule setup, scheduler configuration, and feature-flag approval. Validate real schema, reporting data, authorized roles, large datasets and Android layouts in staging before any rollout.
