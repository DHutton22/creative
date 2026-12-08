# Creative Composites: production schema reconciliation

**Evidence:** Supabase metadata exports collected 8 December 2026. Read-only, no production modifications.

- 71 column entries across 6 relevant tables.
- 25 constraints, 15 RLS policies, 65 enum labels.

## Verified production table shape

### `checklist_assignments` (8 columns)
| Column | PostgreSQL type | Nullable | Default exists |
|---|---|---|---|
| `id` | `uuid` | NO | false |
| `checklist_template_id` | `uuid` | YES | false |
| `machine_id` | `uuid` | YES | false |
| `assigned_to` | `uuid` | YES | false |
| `assigned_by` | `uuid` | YES | false |
| `due_date` | `timestamptz` | YES | false |
| `status` | `text` | YES | true |
| `created_at` | `timestamptz` | YES | true |

### `checklist_runs` (19 columns)
| Column | PostgreSQL type | Nullable | Default exists |
|---|---|---|---|
| `id` | `uuid` | NO | true |
| `template_id` | `uuid` | NO | false |
| `machine_id` | `uuid` | NO | false |
| `user_id` | `uuid` | NO | false |
| `job_number` | `text` | YES | false |
| `part_number` | `text` | YES | false |
| `program_name` | `text` | YES | false |
| `mould_id` | `uuid` | YES | false |
| `shift` | `shift_type` | YES | false |
| `status` | `run_status` | NO | true |
| `started_at` | `timestamptz` | NO | true |
| `completed_at` | `timestamptz` | YES | false |
| `signature` | `text` | YES | false |
| `supervisor_override` | `bool` | NO | true |
| `supervisor_id` | `uuid` | YES | false |
| `notes` | `text` | YES | false |
| `work_centre_id` | `uuid` | YES | false |
| `tpm_level` | `tpm_level` | YES | false |
| `due_date` | `timestamptz` | YES | false |

### `checklist_templates` (15 columns)
| Column | PostgreSQL type | Nullable | Default exists |
|---|---|---|---|
| `id` | `uuid` | NO | true |
| `name` | `text` | NO | false |
| `type` | `template_type` | NO | false |
| `machine_id` | `uuid` | YES | false |
| `version` | `int4` | NO | true |
| `status` | `template_status` | NO | true |
| `json_definition` | `jsonb` | NO | false |
| `created_by` | `uuid` | YES | false |
| `approved_by` | `uuid` | YES | false |
| `approved_at` | `timestamptz` | YES | false |
| `created_at` | `timestamptz` | NO | true |
| `updated_at` | `timestamptz` | NO | true |
| `tpm_level` | `tpm_level` | YES | false |
| `frequency` | `text` | YES | true |
| `folder_id` | `uuid` | YES | false |

### `machines` (13 columns)
| Column | PostgreSQL type | Nullable | Default exists |
|---|---|---|---|
| `id` | `uuid` | NO | true |
| `name` | `text` | NO | false |
| `manufacturer` | `text` | YES | false |
| `model` | `text` | YES | false |
| `serial_number` | `text` | YES | false |
| `location` | `text` | YES | false |
| `status` | `machine_status` | NO | true |
| `risk_category` | `risk_category` | NO | true |
| `description` | `text` | YES | false |
| `image_url` | `text` | YES | false |
| `created_at` | `timestamptz` | NO | true |
| `updated_at` | `timestamptz` | NO | true |
| `work_centre_id` | `uuid` | YES | false |

### `users` (10 columns)
| Column | PostgreSQL type | Nullable | Default exists |
|---|---|---|---|
| `id` | `uuid` | NO | false |
| `email` | `text` | NO | false |
| `name` | `text` | NO | false |
| `role` | `user_role` | NO | true |
| `department` | `text` | YES | false |
| `site` | `text` | YES | false |
| `avatar_url` | `text` | YES | false |
| `created_at` | `timestamptz` | NO | true |
| `updated_at` | `timestamptz` | NO | true |
| `username` | `varchar` | YES | false |

### `work_centres` (6 columns)
| Column | PostgreSQL type | Nullable | Default exists |
|---|---|---|---|
| `id` | `uuid` | NO | true |
| `name` | `text` | NO | false |
| `description` | `text` | YES | false |
| `display_order` | `int4` | YES | true |
| `created_at` | `timestamptz` | NO | true |
| `updated_at` | `timestamptz` | NO | true |

## Constraints and policies by table

### `checklist_assignments`
- Constraint `checklist_assignments_assigned_by_fkey` (f): `FOREIGN KEY (assigned_by) REFERENCES users(id)`
- Constraint `checklist_assignments_assigned_to_fkey` (f): `FOREIGN KEY (assigned_to) REFERENCES users(id)`
- Constraint `checklist_assignments_checklist_template_id_fkey` (f): `FOREIGN KEY (checklist_template_id) REFERENCES checklist_templates(id)`
- Constraint `checklist_assignments_machine_id_fkey` (f): `FOREIGN KEY (machine_id) REFERENCES machines(id)`
- Constraint `checklist_assignments_pkey` (p): `PRIMARY KEY (id)`
- Policy `Admins can manage assignments`: `ALL`, roles `{public}`
- Policy `Operators can view their assignments`: `SELECT`, roles `{public}`

### `checklist_runs`
- Constraint `checklist_runs_machine_id_fkey` (f): `FOREIGN KEY (machine_id) REFERENCES machines(id) ON DELETE RESTRICT`
- Constraint `checklist_runs_mould_id_fkey` (f): `FOREIGN KEY (mould_id) REFERENCES moulds(id) ON DELETE SET NULL`
- Constraint `checklist_runs_pkey` (p): `PRIMARY KEY (id)`
- Constraint `checklist_runs_supervisor_id_fkey` (f): `FOREIGN KEY (supervisor_id) REFERENCES users(id) ON DELETE SET NULL`
- Constraint `checklist_runs_template_id_fkey` (f): `FOREIGN KEY (template_id) REFERENCES checklist_templates(id) ON DELETE RESTRICT`
- Constraint `checklist_runs_user_id_fkey` (f): `FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE RESTRICT`
- Constraint `checklist_runs_work_centre_id_fkey` (f): `FOREIGN KEY (work_centre_id) REFERENCES work_centres(id) ON DELETE SET NULL`
- Policy `Users can create runs`: `INSERT`, roles `{public}`
- Policy `Users can update own runs`: `UPDATE`, roles `{public}`
- Policy `Users can view own runs`: `SELECT`, roles `{public}`

### `checklist_templates`
- Constraint `checklist_templates_approved_by_fkey` (f): `FOREIGN KEY (approved_by) REFERENCES users(id) ON DELETE SET NULL`
- Constraint `checklist_templates_created_by_fkey` (f): `FOREIGN KEY (created_by) REFERENCES users(id) ON DELETE SET NULL`
- Constraint `checklist_templates_folder_id_fkey` (f): `FOREIGN KEY (folder_id) REFERENCES checklist_folders(id) ON DELETE RESTRICT`
- Constraint `checklist_templates_frequency_check` (c): `CHECK ((frequency = ANY (ARRAY['once'::text, 'daily'::text, 'weekly'::text, 'monthly'::text, 'quarterly'::text, 'annually'::text])))`
- Constraint `checklist_templates_machine_id_fkey` (f): `FOREIGN KEY (machine_id) REFERENCES machines(id) ON DELETE SET NULL`
- Constraint `checklist_templates_pkey` (p): `PRIMARY KEY (id)`
- Policy `Admins and supervisors can manage templates`: `ALL`, roles `{public}`
- Policy `Authenticated users can view active templates`: `SELECT`, roles `{public}`

### `machines`
- Constraint `machines_pkey` (p): `PRIMARY KEY (id)`
- Constraint `machines_work_centre_id_fkey` (f): `FOREIGN KEY (work_centre_id) REFERENCES work_centres(id) ON DELETE SET NULL`
- Policy `Admins can manage machines`: `ALL`, roles `{public}`
- Policy `Authenticated users can view machines`: `SELECT`, roles `{public}`

### `users`
- Constraint `users_email_key` (u): `UNIQUE (email)`
- Constraint `users_id_fkey` (f): `FOREIGN KEY (id) REFERENCES auth.users(id) ON DELETE CASCADE`
- Constraint `users_pkey` (p): `PRIMARY KEY (id)`
- Policy `Admins can manage users`: `ALL`, roles `{public}`
- Policy `Users can insert own profile`: `INSERT`, roles `{public}`
- Policy `Users can update own profile`: `UPDATE`, roles `{public}`
- Policy `Users can view all users`: `SELECT`, roles `{public}`

### `work_centres`
- Constraint `work_centres_name_key` (u): `UNIQUE (name)`
- Constraint `work_centres_pkey` (p): `PRIMARY KEY (id)`
- Policy `Admins can manage work centres`: `ALL`, roles `{public}`
- Policy `Authenticated users can read work centres`: `SELECT`, roles `{public}`

## Key implementation decisions

1. **Do not replay `supabase/schema.sql` against production.** The checked-in initial-install script differs from these exported table shapes. In particular, verify the actual template JSON field and run status enums before writing a completion-linking service.
2. `checklist_assignments` exists and must be included in compatibility testing. Its existing policies allow managers to manage assignments and operators to view their own assignments.
3. The installed `get_user_role(auth.uid())` helper is used in several RLS policies. A production candidate must reuse a reviewed trusted role check rather than a client-supplied role.
4. The schema exports do **not** include exact column-default expressions, all function bodies, all grants or a verified replayable migration chain. These must be reviewed before an executable production migration is approved.
5. The isolated test fixture is deliberately simplified. Green tests prove prototype behavior only, not production compatibility.
6. Keep `main`, the existing folder system, production Supabase and Vercel production untouched until the full integration release candidate is validated.

## Current blockers to a production-ready migration

- Confirm current `get_user_role` function owner, `SECURITY DEFINER` settings and applicable grants.
- Reproduce actual Supabase Auth and table policies in the isolated baseline.
- Validate schedule effective-date overlap constraints, atomic completion linking and concurrent retries.
- Confirm actual checklist-run completion path and nullable obligation references.
- Test read-only API and authenticated role behavior with signed synthetic sessions.
- Verify fresh backup and rollback procedure before any production execution.
