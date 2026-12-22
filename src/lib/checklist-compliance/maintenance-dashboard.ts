import { londonDate, presetRange, type DashboardRow } from "./advanced-dashboard.ts";

export type Projection = {
  id: string;
  nominal_date: string;
  machine_id: string;
  machine_name: string;
  template_id: string;
  template_name: string;
  work_centre_id: string | null;
  work_centre_name: string;
  frequency: string;
};

export function projectDailyDates(
  schedule: { frequency: string; schedule_mode: string; anchor_date: string; effective_from: string; effective_until: string | null; operating_weekdays: number[] },
  assignment: { id: string; effective_from: string; effective_until: string | null },
  from: string, to: string, existing: ReadonlySet<string>,
): string[] {
  if (schedule.frequency !== "daily" || schedule.schedule_mode !== "fixed_schedule") return [];
  const dates: string[] = [];
  for (let date = from; date <= to;) {
    const day = new Date(`${date}T00:00:00Z`);
    const weekday = day.getUTCDay() || 7;
    if (date >= schedule.anchor_date && date >= schedule.effective_from && date >= assignment.effective_from &&
        (!schedule.effective_until || date <= schedule.effective_until) &&
        (!assignment.effective_until || date <= assignment.effective_until) &&
        schedule.operating_weekdays.includes(weekday) && !existing.has(`${assignment.id}:${date}`)) dates.push(date);
    day.setUTCDate(day.getUTCDate() + 1);
    date = day.toISOString().slice(0, 10);
  }
  return dates;
}

export function projectInitialWeeklyDate(
  schedule: { frequency: string; schedule_mode: string; anchor_date: string; effective_from: string; effective_until: string | null },
  assignment: { id: string; effective_from: string; effective_until: string | null },
  from: string, to: string, existingAssignments: ReadonlySet<string>,
): string | null {
  if (schedule.frequency !== "weekly" || schedule.schedule_mode !== "previous_completion" || existingAssignments.has(assignment.id)) return null;
  const date = [schedule.anchor_date, schedule.effective_from, assignment.effective_from].sort().at(-1)!;
  return date >= from && date <= to && (!schedule.effective_until || date <= schedule.effective_until) &&
    (!assignment.effective_until || date <= assignment.effective_until) ? date : null;
}

export function maintenanceStatus(row: DashboardRow, now: Date): string {
  if (row.status === "completed_on_time" || row.status === "completed_late") return "Completed";
  if (row.status !== "outstanding") return row.status;
  if (Date.parse(row.due_at) < now.getTime()) return "Overdue";
  return londonDate(new Date(row.due_at)) === londonDate(now) ? "Due today" : "Upcoming";
}

export function daysOverdue(dueAt: string, now: Date): number {
  const date = (value: string) => Date.parse(`${value}T00:00:00Z`);
  return Math.max(0, Math.round((date(londonDate(now)) - date(londonDate(new Date(dueAt)))) / 86400000));
}

export function maintenanceGroups(rows: readonly DashboardRow[], now: Date) {
  const { from, to } = presetRange("this-week", now);
  const overdue = rows.filter(row => row.status === "outstanding" && Date.parse(row.due_at) < now.getTime())
    .sort((a, b) => a.due_at.localeCompare(b.due_at));
  const outstanding = rows.filter(row => row.status === "outstanding" && Date.parse(row.due_at) >= now.getTime())
    .sort((a, b) => a.due_at.localeCompare(b.due_at));
  const week = rows.filter(row => row.nominal_date >= from && row.nominal_date <= to &&
    ["outstanding", "completed_on_time", "completed_late"].includes(row.status));
  return { overdue, outstanding, week };
}

export function weekDates(now: Date): string[] {
  const { from } = presetRange("this-week", now);
  return Array.from({ length: 7 }, (_, index) => {
    const date = new Date(`${from}T00:00:00Z`);
    date.setUTCDate(date.getUTCDate() + index);
    return date.toISOString().slice(0, 10);
  });
}
