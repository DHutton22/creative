# Lint follow-up

This note tracks lint findings and fixes separately from the dependency update. The baseline was measured on `follow-up/lint-errors`, based directly on `stage2/operator-checklist` at `3a38621e48a092111b84616ea1bb0951b5819939`. It was captured before lint fixes with `npm run lint -- --format json`.

Baseline: 56 errors and 30 warnings across 27 files.

The fixes in this branch do not change ordered-answer save logic, failure-comment logic, or the compliance migration.

## Baseline errors by rule and file

- `react-hooks/set-state-in-effect` (13): `src/app/(auth)/login/page.tsx` 69:5; `src/app/(dashboard)/admin/templates/folders/page.tsx` 110:7; `src/app/(dashboard)/admin/templates/new/page.tsx` 216:5; `src/app/(dashboard)/admin/templates/page.tsx` 83:7; `src/app/(dashboard)/checklists/page.tsx` 66:5; `src/app/(dashboard)/reports/page.tsx` 128:5; `src/app/(dashboard)/work-centres/page.tsx` 63:5, 108:7; `src/components/OnboardingTour.tsx` 187:5, 192:7; `src/components/TrafficLightDashboard.tsx` 102:5; `src/components/ui/camera-capture.tsx` 78:5; `src/contexts/tour-context.tsx` 25:5.
- `react-hooks/immutability` (16): `src/app/(dashboard)/admin/machines/[id]/page.tsx` 102:5; `src/app/(dashboard)/admin/machines/page.tsx` 82:5; `src/app/(dashboard)/admin/templates/[id]/page.tsx` 211:5; `src/app/(dashboard)/admin/templates/new/page.tsx` 214:5; `src/app/(dashboard)/admin/users/page.tsx` 89:5; `src/app/(dashboard)/admin/work-centres/page.tsx` 54:5; `src/app/(dashboard)/checklists/[id]/page.tsx` 34:5; `src/app/(dashboard)/checklists/[id]/run/page.tsx` 166:10; `src/app/(dashboard)/checklists/new/page.tsx` 81:5; `src/app/(dashboard)/machines/[id]/page.tsx` 79:5; `src/app/(dashboard)/maintenance/new/page.tsx` 49:5; `src/app/(dashboard)/maintenance/page.tsx` 42:5; `src/app/(dashboard)/work-centres/[id]/page.tsx` 61:5, 62:5; `src/components/CommandCenterPanel.tsx` 75:7, 76:7.
- `@typescript-eslint/no-explicit-any` (17): `src/app/(dashboard)/reports/page.tsx` 112:63, 119:19, 243:53; `src/app/(dashboard)/work-centres/page.tsx` 89:19; `src/app/api/checklist-status/route.ts` 57:61, 102:19, 123:46; `src/app/api/reports/route.ts` 83:30, 114:46, 122:9, 122:17, 128:30, 151:46, 166:9, 166:17, 170:62; `src/components/CommandCenterPanel.tsx` 58:54.
- `react/no-unescaped-entities` (3): `src/app/(dashboard)/admin/technical-docs/page.tsx` 604:110; `src/app/(dashboard)/checklists/new/page.tsx` 261:37, 398:18.
- `react-hooks/purity` (6): `src/components/OnboardingTour.tsx` 272:25, 273:26, 276:24, 277:23, 278:35, 279:34.
- `prefer-const` (1): `src/components/CommandCenterPanel.tsx` 245:13.

## Current result after reversion

The eight effect/function changes that had added `react-hooks/exhaustive-deps` suppressions were reverted (not retained or rewritten): `src/app/(dashboard)/work-centres/[id]/page.tsx`, `src/app/(dashboard)/checklists/[id]/page.tsx`, `src/app/(dashboard)/maintenance/new/page.tsx`, `src/app/(dashboard)/admin/machines/[id]/page.tsx`, `src/app/(dashboard)/maintenance/page.tsx`, `src/app/(dashboard)/machines/[id]/page.tsx`, `src/app/(dashboard)/admin/templates/new/page.tsx`, and `src/app/(dashboard)/admin/templates/[id]/page.tsx`. `src/app/(dashboard)/checklists/[id]/run/page.tsx` and the three behavior-sensitive files were also restored to their Stage 2 versions. `npm run lint` reported:

`✖ 41 problems (23 errors, 18 warnings)`

Errors, grouped by rule and file:

- `react-hooks/set-state-in-effect` (6): `src/app/(dashboard)/admin/templates/folders/page.tsx` 110:7; `src/app/(dashboard)/admin/templates/page.tsx` 83:7; `src/components/OnboardingTour.tsx` 187:5, 192:7; `src/components/TrafficLightDashboard.tsx` 102:5; `src/contexts/tour-context.tsx` 25:5.
- `react-hooks/immutability` (3): `src/app/(dashboard)/admin/users/page.tsx` 89:5; `src/components/CommandCenterPanel.tsx` 75:7, 76:7. The API/reporting handler and panel changes were reverted to Stage 2 rather than keeping behavior-changing rewrites.
- `@typescript-eslint/no-explicit-any` (13): `src/app/api/checklist-status/route.ts` 57:61, 102:19, 123:46; `src/app/api/reports/route.ts` 83:30, 114:46, 122:9, 122:17, 128:30, 151:46, 166:9, 166:17, 170:62; `src/components/CommandCenterPanel.tsx` 58:54.
- `prefer-const` (1): `src/components/CommandCenterPanel.tsx` 245:13.

The 18 warnings are 9 `@next/next/no-img-element`, 1 `@next/next/no-page-custom-font`, 6 `@typescript-eslint/no-unused-vars`, and 2 `react-hooks/exhaustive-deps` (the panel's `fetchHistory`/`fetchOperators` dependencies and `src/contexts/toast-context.tsx` 204:17). No new `react-hooks/exhaustive-deps` suppressions remain in the lint changes.

The errors in the restored files are recorded rather than hidden or addressed with behavior-changing edits. The lint follow-up does not change ordered-answer save logic, failure-comment logic, or the compliance migration.
