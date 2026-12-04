# Checklist folders and compliance design — review only

This note accompanies `checklist-folders-compliance-draft.sql`. It is a proposal only: **no migration has been run**.

## Frequency model

Each template gets one schedule setting with its own frequency: every shift, daily, weekly, monthly, quarterly, biannual (six months), or annual. For frequencies other than every shift, administrators select a fixed-anchor calendar schedule or an interval anchored to the previous completed occurrence, plus the first anchor date, due time, and timezone. The frequency is captured on each expected occurrence so later schedule changes do not rewrite old compliance history.

Every-shift templates must be associated with actual operating-shift records for the machine or its work centre. Occurrence identity includes the local operating date and shift, not just the calendar date. Shift calendars must describe operating weekdays, local start/end time, timezone, validity period, and optional machine override; overnight and daylight-saving transitions need explicit, tested rules.

## Compliance ledger and deduplication

`checklist_obligations` is the authoritative expected-work ledger. It records an idempotent unique period key for each template + machine + expected occurrence, with a due timestamp and historical result. Assignments and runs reference this row; dashboards count the obligation once even when both links exist. A completion transaction records the selected run and compares its completion timestamp with the obligation deadline. Earlier periods remain overdue/history rows rather than being replaced by the latest run.

A formal resolution or exclusion must include an authorized actor, timestamp, and reason. Machine-out-of-service and checklist-suspension periods suppress generation for matching occurrences. Existing obligations are not silently erased; explicit, audited actions determine whether an already-created obligation is resolved/excluded. The mock interface demonstrates the user-facing action, but it does not persist it.

## Folder model

Folders are rows with a nullable parent reference; templates keep their existing IDs, JSON checklist definitions, and run relationships, plus a nullable folder reference. Existing templates remain unfiled until an administrator moves them. Empty-only deletion avoids accidental loss of child folders or checklists.

## Before real data integration

- Inspect the development Supabase project (never production) to confirm whether the optional assignment/skip tables and work-centre tables exist and their current policies.
- Confirm role/permission expectations, timezone, machine-to-work-centre scope, shift calendars, fixed-date rules, and how suspended schedules resume.
- Implement the idempotent obligation-generation and completion-link transaction, historical reporting, assignment/run linking, and migration/backfill strategy as a separately reviewed change.
- Add tests for every cadence, shift boundaries, deadline equality, timezone/DST, repeated runs, shared assignment/run obligation, exclusions, and historical missed obligations.
- Only then connect a preview to the separate development Supabase project. Do not copy production credentials or run this SQL against production.
