# Checklist completion transaction package

**Scope:** An isolated, test-only transaction prototype for the real checklist completion workflow. No production RPC is deployed.

## Included
- `supabase/tests/compliance-completion-rpc-test-only.sql`: temporary PostgreSQL function and synthetic tests, all inside `BEGIN`/`ROLLBACK`.

## Covered by the prototype
1. Run and obligation rows are locked before completion.
2. Checklist template and machine must match.
3. Run completion timestamp and obligation completion status are updated within one SQL transaction.
4. On-time and late results are classified against the obligation's due time.
5. Repeating the same successful completion is idempotent.
6. Wrong-machine runs and second links are rejected.
7. Unstarted/missed obligations remain outstanding.

## Known limitations
- This SQL is designed for the existing simplified `compliance_*` test fixture, not the live production schema.
- The temporary function is **not authenticated** and must never be deployed as a production RPC.
- The simplified test fixture does not include the actual `checklist_runs.status` field; aborted-run behavior is only a placeholder and is **not** production complete.
- The prototype does not test concurrent transactions, signed Supabase Auth sessions, authorization, audit events, or the existing answer-saving API.
- The SQL has **not** been executed as part of package preparation. A green GitHub test is required before treating it as validated.

## Install and run
1. On GitHub `development`, upload `compliance-completion-rpc-test-only.sql` to `supabase/tests/`.
2. Open `.github/workflows/compliance-integration-isolated.yml`.
3. Within the `Run isolated SQL constraint tests` block, **after** the existing compliance end-to-end and role-based test commands and **before** the `Stop local Supabase` step, add:

```yaml
          psql -v ON_ERROR_STOP=1 -f supabase/tests/compliance-completion-rpc-test-only.sql
```

4. Commit on `development` and check **Actions → Compliance Integration - Isolated**. If red, inspect the first SQL error and do not modify production.

## Next engineering gate
Design the production-compatible, signed-session-authorized RPC using the real `checklist_runs` schema and `get_user_role` behavior. Test aborted runs, unscheduled checklists, concurrency and failure rollback. Only then enable the currently disabled completion feature flag in a safe environment.

**Never execute this SQL in production Supabase.**
