# Actual checklist completion: final integration gate

This package documents the candidate database transaction contract for the real `checklist-runs` route. It is **not deployable** yet and does not replace the operator workflow.

## Confirmed from user-supplied code
- `checklist-start/route.ts` creates runs with `template_id`, `machine_id`, `user_id`, `status`, `started_at`, optional `due_date` and `job_number`.
- `checklist-answers/route.ts` upserts answers by `(run_id,item_id)` under the cookie-session Supabase client. Do not modify this working flow.
- `checklist-runs/route.ts` updates status and completion timestamp under the cookie-session Supabase client. The development candidate has a disabled `COMPLIANCE_COMPLETION_RPC_ENABLED` switch.

## Critical design choice
**Associate the obligation at checklist start, not from browser dueDate at completion.** The server must find exactly one applicable obligation using the authoritative schedule and machine, or preserve unscheduled behavior. Never trust client-supplied due dates for compliance.

## Database function candidate
The SQL is deliberately commented out and contains explicit review blockers. It is provided for engineering review, **not execution**. In particular, a `SECURITY INVOKER` function cannot bypass RLS to update an obligation. A narrowly scoped `SECURITY DEFINER` implementation requires verified caller checks, locked-down search path, grants and an audit trail.

## Required acceptance tests before enabling
1. Real signed Auth user completes own run; a different operator cannot complete it.
2. Admin/supervisor permissions match the actual deployed `get_user_role` and RLS policies.
3. Start binds a run to the correct schedule occurrence without using browser `dueDate`.
4. Existing unscheduled checklists start, save answers and complete unchanged.
5. Aborted runs never count as completed; repeated completion is idempotent.
6. Concurrent requests cannot link a run twice or complete the wrong obligation.
7. Transaction failure leaves both run and obligation unchanged.
8. Audit events are immutable and record actor/time/reason.
9. Production-compatible schema and rollback plan pass in an isolated environment.

## Recommended next engineering work
Create one cohesive **development-only** implementation covering the start-time association, a reviewed privileged transaction function, and the disabled completion API branch. Do not enable the feature flag until signed-session integration tests pass.

**No SQL has been run. No production database or live app changes have been made.**
