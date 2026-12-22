import assert from "node:assert/strict";
import test from "node:test";
import { daysOverdue, maintenanceGroups, maintenanceStatus, projectDailyDates, projectInitialWeeklyDate, weekDates } from "./maintenance-dashboard.ts";
import type { DashboardRow } from "./advanced-dashboard.ts";

const row = (id: string, due: string, status: DashboardRow["status"]): DashboardRow => ({
  id, template_id: "t", machine_id: "m", occurrence_key: id, due_at: due, status,
  completed_at: status === "completed_on_time" ? due : null, nominal_date: "2026-03-29",
  completed_run_id: null, schedule_version_id: "s", machine_name: "M", work_centre_id: null,
  work_centre_name: "Unknown", template_name: "T", frequency: "daily", started: false,
});

test("London week, due today, overdue and completed remain correct across spring clock change", () => {
  const now = new Date("2026-03-29T23:15:00Z");
  assert.deepEqual(weekDates(now), ["2026-03-30", "2026-03-31", "2026-04-01", "2026-04-02", "2026-04-03", "2026-04-04", "2026-04-05"]);
  const today = row("today", "2026-03-30T06:00:00Z", "outstanding");
  const late = row("late", "2026-03-29T12:00:00Z", "outstanding");
  const done = row("done", "2026-03-29T12:00:00Z", "completed_on_time");
  assert.equal(maintenanceStatus(today, now), "Due today");
  assert.equal(maintenanceStatus(late, now), "Overdue");
  assert.equal(maintenanceStatus(done, now), "Completed");
  assert.equal(daysOverdue(late.due_at, now), 1);
  const groups = maintenanceGroups([today, late, done], now);
  assert.deepEqual(groups.overdue.map(item => item.id), ["late"]);
  assert.deepEqual(groups.outstanding.map(item => item.id), ["today"]);
});

test("daily projections respect effective dates, weekdays and existing obligations; rolling weekly is not invented", () => {
  const schedule = { frequency: "daily", schedule_mode: "fixed_schedule", anchor_date: "2026-03-01",
    effective_from: "2026-03-01", effective_until: "2026-04-03", operating_weekdays: [1, 2, 3, 4, 5] };
  const assignment = { id: "a", effective_from: "2026-03-31", effective_until: null };
  assert.deepEqual(projectDailyDates(schedule, assignment, "2026-03-30", "2026-04-05", new Set(["a:2026-04-01"])), ["2026-03-31", "2026-04-02", "2026-04-03"]);
  assert.deepEqual(projectDailyDates({ ...schedule, frequency: "weekly", schedule_mode: "previous_completion" }, assignment, "2026-03-30", "2026-04-05", new Set()), []);
  const weekly = { ...schedule, frequency: "weekly", schedule_mode: "previous_completion" };
  assert.equal(projectInitialWeeklyDate(weekly, assignment, "2026-03-30", "2026-04-05", new Set()), "2026-03-31");
  assert.equal(projectInitialWeeklyDate(weekly, assignment, "2026-03-30", "2026-04-05", new Set(["a"])), null);
});
