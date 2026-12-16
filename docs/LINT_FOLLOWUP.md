# Lint follow-up

This note records the existing lint findings separately from the dependency update. They were collected on `security/dependency-updates` after it was rebased onto `stage2/operator-checklist`. No lint fixes are included in that dependency branch.

Command: `npm run lint`

Result: failed with 56 errors and 30 warnings across 27 files.

Errors by rule:

- `react-hooks/set-state-in-effect` (13): synchronous state updates in effects.
- `react-hooks/immutability` (16): access to variables before declaration.
- `@typescript-eslint/no-explicit-any` (17): explicit `any` types.
- `react/no-unescaped-entities` (3): unescaped apostrophes in JSX.
- `react-hooks/purity` (6): impure calls during render.
- `prefer-const` (1): reassignment is not needed.

Locations:

- `src/app/(auth)/login/page.tsx`: 69:5
- `src/app/(dashboard)/admin/machines/[id]/page.tsx`: 102:5
- `src/app/(dashboard)/admin/machines/page.tsx`: 82:5
- `src/app/(dashboard)/admin/technical-docs/page.tsx`: 604:110
- `src/app/(dashboard)/admin/templates/[id]/page.tsx`: 211:5
- `src/app/(dashboard)/admin/templates/folders/page.tsx`: 110:7
- `src/app/(dashboard)/admin/templates/new/page.tsx`: 214:5, 216:5
- `src/app/(dashboard)/admin/templates/page.tsx`: 83:7
- `src/app/(dashboard)/admin/users/page.tsx`: 89:5
- `src/app/(dashboard)/admin/work-centres/page.tsx`: 54:5
- `src/app/(dashboard)/checklists/[id]/page.tsx`: 34:5
- `src/app/(dashboard)/checklists/[id]/run/page.tsx`: 166:10
- `src/app/(dashboard)/checklists/new/page.tsx`: 81:5, 261:37, 398:18
- `src/app/(dashboard)/checklists/page.tsx`: 66:5
- `src/app/(dashboard)/machines/[id]/page.tsx`: 79:5
- `src/app/(dashboard)/maintenance/new/page.tsx`: 49:5
- `src/app/(dashboard)/maintenance/page.tsx`: 42:5
- `src/app/(dashboard)/reports/page.tsx`: 112:63, 119:19, 128:5, 243:53
- `src/app/(dashboard)/work-centres/[id]/page.tsx`: 61:5, 62:5
- `src/app/(dashboard)/work-centres/page.tsx`: 63:5, 89:19, 108:7
- `src/app/api/checklist-status/route.ts`: 57:61, 102:19, 123:46
- `src/app/api/reports/route.ts`: 83:30, 114:46, 122:9, 122:17, 128:30, 151:46, 166:9, 166:17, 170:62
- `src/components/CommandCenterPanel.tsx`: 58:54, 75:7, 76:7, 245:13
- `src/components/OnboardingTour.tsx`: 187:5, 192:7, 272:25, 273:26, 276:24, 277:23, 278:35, 279:34
- `src/components/TrafficLightDashboard.tsx`: 102:5
- `src/components/ui/camera-capture.tsx`: 78:5
- `src/contexts/tour-context.tsx`: 25:5

These are a triage list, not a claim that every finding predates the Stage 2 branch. Review and resolve them in a dedicated lint follow-up.
