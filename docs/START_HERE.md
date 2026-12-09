# Real checklist integration: first controlled application change

This package begins actual application integration on the `development` branch, while keeping the existing operator workflow unchanged by default.

## Included files
- `src/app/api/checklist-runs/route.ts`: candidate route with an opt-in, non-production RPC branch and the original completion path preserved as the default.
- `src/lib/checklist-compliance/completion-bridge.ts` and `.test.ts`: reusable RPC contract helper and 3 passing pure tests.
- `supabase/review-only/COMPLETION_RPC_DESIGN_NOT_EXECUTABLE.md`: requirements for a safe atomic database RPC. Not a migration.

## Critical safety
- `COMPLIANCE_COMPLETION_RPC_ENABLED` must remain **unset**. Never enable this flag in Vercel yet.
- No RPC implementation is provided, no SQL is executed, and no production Supabase or `main` branch is changed.
- The candidate route has not been built in the full Next.js repository; validate the Vercel `development` build before any further action.
- No change is made to `checklist-start/route.ts` or `checklist-answers/route.ts`.
- The original status update code is intentionally retained, including its server-side Supabase cookie session and RLS behavior.

## Install in GitHub
1. Work on `development` only.
2. Before replacing `src/app/api/checklist-runs/route.ts`, compare its current contents to the route you supplied in chat. **If it has changed since then, stop and reconcile the differences.**
3. Upload the candidate route and two helper files to their exact paths, and the RPC design document under `supabase/review-only`.
4. Commit and check Vercel development build plus GitHub tests. Do not deploy to `main`.
5. Leave the feature flag off. Confirm ordinary checklist start, answer saving and completion remain unchanged in a safe development environment. If the development deployment lacks Supabase credentials, the build check alone cannot validate runtime behavior.

## Next gate
Implement the reviewed transactional RPC against a faithful data-free Supabase baseline and test real signed-user authorization, run linking, retries and rollback. Only then enable the feature flag in an isolated environment.
