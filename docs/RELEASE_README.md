# Creative Composites Compliance: consolidated implementation source

## Status: IMPLEMENTATION CANDIDATE, NOT DEPLOYED OR APPROVED

This is one coherent code package for the configured daily JunAir and rolling weekly Plant Equipment schedules. It contains the database generator and transaction functions, start and completion routes, protected reporting API, internal generator endpoint, and dashboard. It has **not** been integrated with the current `main` repository or runtime-tested against production-compatible Supabase Auth and policies. Do not run the migration or merge directly to `main`.

## Included files
- `supabase/migrations/20261210_compliance_runtime_CANDIDATE.sql`
- `src/app/api/checklist-start/route.ts`
- `src/app/api/checklist-runs/route.ts`
- `src/app/api/admin/compliance-obligations/route.ts`
- `src/app/api/internal/compliance-generate/route.ts`
- `src/app/(dashboard)/admin/dashboard/compliance-live/page.tsx`
- `src/lib/checklist-compliance/dashboard-records.ts`

## Behavior
- Fixed daily weekday requirements are generated for the specified day.
- The initial previous-completion weekly requirement is generated from its anchor date; after completion, the next is created 7 London calendar days later.
- Starting a run attempts to claim one due-today, unclaimed obligation. Unscheduled runs continue through the same route.
- Completion updates the run and obligation in one transaction, logs an event, and does not mark aborted checks completed.
- Reporting is authenticated, role restricted and paginated up to 50,000 records. The UI displays IDs until names are joined by the approved API.
- Existing answer-saving API is not changed.

## Known blockers before release
1. **Security:** start RPC currently checks active template/machine and provisioned user but does not reproduce all existing operator competency and checklist assignment policies. As a `SECURITY DEFINER` function it must be restricted further before production.
2. **Occurrence matching:** current start logic only claims due-today occurrences. Late starts and future starts require an agreed policy, otherwise some runs will be unscheduled even when a matching obligation exists.
3. **Generator:** the internal route requires `CRON_SECRET`, `SUPABASE_SERVICE_ROLE_KEY`, and a trusted external daily trigger. No production cron is configured in this package. Never expose the service-role key to the browser.
4. **Schema:** all SQL functions must be tested against the exact production enums, defaults, grants and triggers; PostgreSQL function creation alone does not validate every branch.
5. **Audit:** confirm immutable events, role grants, RLS and transaction concurrency.
6. **Dashboard:** server-side joins for template/machine names and filtering/aggregation for larger datasets remain to be implemented.
7. **Live application:** compare the supplied route replacements with current `main` before using them; this package was generated from the code pasted in the conversation, not a current repository clone.
8. **Weekly schedule:** seven local calendar days after completion is assumed; daylight-saving behavior and late completion rules need acceptance.
9. **Permissions:** review role-based read API with signed real sessions; no bypass in middleware.

## Safe release order
1. On `release/compliance-live`, compare and integrate these files as a batch. Do not copy the SQL into the live SQL Editor yet.
2. In one isolated environment mirroring the actual live schema, run the migration and a signed-user test covering daily generation, start, answers, complete, abort, duplicate/concurrent calls and unauthorized access.
3. Resolve all blockers and review backup/rollback. The backup from 9 December is not a point-in-time restore and may lose subsequent submissions.
4. Apply approved SQL in a quiet change window. Configure a trusted daily trigger and private secrets, with feature switches initially off.
5. Deploy reviewed application code, then enable start/completion/reporting/generator in a controlled order. Verify the first actual obligations and existing operator flows.
6. Revert feature switches and deployment first if necessary. Do not drop tables with obligations or restore the entire database without accounting for new checklist records.

**No production SQL, GitHub commit, merge, or Vercel mutation was performed by preparing this package.**
