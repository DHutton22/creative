# Restricted checklist-completion function: isolated test package

**Test-only, not a production migration.** This package tests the authorization boundary for a privileged SQL function against the earlier simplified Supabase Local fixture. No live checklist data, credentials, or production changes are involved.

## Files
- `supabase/tests/compliance-restricted-rpc-test-only.sql`: temporary function, synthetic ownership/obligation links, simulated JWT identities, denial and completion checks. Wrapped in `BEGIN`/`ROLLBACK`.

## What it exercises
- Authenticated caller identity comes from `auth.uid()`, not request body.
- The function is `SECURITY DEFINER` with empty `search_path` and explicit table references.
- Anonymous role has no EXECUTE grant; authenticated role has only function EXECUTE.
- A different operator cannot complete another operator's synthetic run.
- Run-to-obligation association is explicit, not guessed from the first outstanding check.
- Run and obligation must refer to the same template and machine.
- The function updates run completion and obligation status within one transaction.

## Important limitations
- The test fixture does **not** include production `checklist_runs.user_id`, `status`, `obligation_id`, audit events or real RLS. Ownership is represented by a separate **synthetic test table**, not hardcoded inside the function.
- `request.jwt.claim.sub` is simulated; no signed JWT or actual Supabase Auth session is tested.
- Abort status cannot be persisted in this simplified fixture, so abort semantics are not validated end-to-end.
- The test function is not the production `complete_checklist_run_with_compliance` RPC and must never be enabled in Vercel.
- The SQL has not been executed during package preparation. The GitHub Actions run is the first database execution gate.

## Installation
1. On GitHub **`development`**, upload `compliance-restricted-rpc-test-only.sql` to `supabase/tests/`.
2. In `.github/workflows/compliance-integration-isolated.yml`, inside `Run isolated SQL constraint tests`, add the following after existing completion tests and before the stop step:

```yaml
          psql -v ON_ERROR_STOP=1 -f supabase/tests/compliance-restricted-rpc-test-only.sql
```

3. Commit to `development` and inspect **Compliance Integration - Isolated**. Do not edit `main` or production Supabase.
4. If green, it confirms the simulated authorization prototype only. The actual production-compatible function still requires signed-session and real-schema testing.

## Production implementation gates
- Use `checklist_runs.user_id` and the deployed `get_user_role` helper, not synthetic ownership tables.
- Use the authoritative `checklist_runs.obligation_id` populated at checklist start.
- Lock the run and obligation in a consistent order and preserve idempotence.
- Handle aborted, unscheduled, late and already-completed runs correctly.
- Add immutable audit events and exact grants/policies.
- Validate concurrent submissions and rollback against a faithful, data-free schema.
- Keep `COMPLIANCE_COMPLETION_RPC_ENABLED` unset until all gates pass.
