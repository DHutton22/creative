# Compliance release package: corrected, fail-closed candidate

## Status
**NOT APPROVED FOR PRODUCTION.** This package corrects the release boundary and supplies a secure, disabled generator endpoint. It does **not** pretend that unverified operator authorization is safe to deploy.

## Included
- `supabase/01_compliance_runtime_candidate.sql`: idempotent daily/initial weekly generator, unique active claim constraint, and fail-closed start/completion RPC signatures. No browser EXECUTE grants for unfinished RPCs.
- `src/app/api/internal/compliance-generate/route.ts`: authenticated-by-secret internal generator endpoint, disabled by default, with London-local date calculation.
- This release document.

## Already present in your release branch
- Checklist start and completion API routes, protected reporting API, dashboard and adapters, and the green application build.
- Live compliance tables, schedules and nullable checklist run obligation link.

## Mandatory remaining implementation before activation
1. Replace the fail-closed start RPC body with an authorization check that matches the **actual** production checklist assignment/competency policy, then atomically claim the correct occurrence and create the run.
2. Replace the fail-closed completion RPC body with atomic run + obligation + immutable audit update, idempotent retries, abort handling and seven-local-day rolling weekly generation.
3. Verify exact deployed enums, triggers, function grants and the application’s run/answer paths. Test signed Auth users and concurrent starts in an isolated production-shaped database.
4. Configure a private scheduled trigger for the generator, and test it. The generator function alone does not run automatically.
5. Complete API joins/aggregation and reconcile role access. Never add the real dashboard to the mock authentication bypass list.

## Deployment controls
- Keep `COMPLIANCE_START_RPC_ENABLED`, `COMPLIANCE_COMPLETION_RPC_ENABLED`, `COMPLIANCE_REPORTING_ENABLED`, and `COMPLIANCE_GENERATOR_ENABLED` unset.
- Do not run the SQL against production or merge PR #3 until the missing RPC bodies are implemented and the integrated release is validated.
- Keep the current live checklist route, answer saving, photographs and folder manager unchanged.
- Preserve the 9 December backup and account for records created since then if recovery is needed.

## Single next engineering action
Integrate the exact production authorization logic and atomic completion behavior into this candidate, then run one signed-user/concurrency validation. The SQL is intentionally fail-closed so it cannot accidentally activate an insecure workflow.
