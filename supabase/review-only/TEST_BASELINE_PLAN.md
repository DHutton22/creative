# Faithful data-free baseline plan

This is a **reconciliation plan**, not a claimed production clone.

## Evidence already supplied
- 71 current columns from six relevant tables.
- 25 constraints across those tables.
- 15 current RLS policies, including the `get_user_role(auth.uid())` helper.
- 65 enum labels.
- Earlier public function definitions and additional table metadata.

## Construction method
1. Start Supabase Local (Auth and standard roles provided by the platform).
2. Recreate application enum types and tables from the **current catalog exports**, not the older initial-install SQL. Use reviewed column-default expressions and all current constraints.
3. Apply actual deployed functions/triggers and reviewed grants/policies in dependency order. Do not copy real user rows, tokens, passwords or checklist data.
4. Seed synthetic Auth identities through supported test mechanisms, then synthetic machines/templates/runs.
5. Apply a separate test version of the compliance candidate and run constraint, RLS, role, run-linking and concurrency tests.
6. Compare the baseline's schema metadata against the production export before claiming fidelity.

## Missing verification
- Exact current column-default expressions and relevant function/trigger definitions need a controlled review; catalog exports intentionally omitted some of these.
- Exact production grants, function ownership and RLS execution context need verification.
- Current checklist completion API must be inspected before modifying it.

Until these are reconciled, the candidate migration remains **NO-GO** for production execution.
