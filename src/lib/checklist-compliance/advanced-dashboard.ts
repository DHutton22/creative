import { mapDashboardRows, summarizeDashboard, type Obligation } from './dashboard-records.ts';

export type DashboardRow = Obligation & {
  nominal_date: string;
  completed_run_id: string | null;
  schedule_version_id: string;
  machine_name: string;
  work_centre_id: string | null;
  work_centre_name: string;
  template_name: string;
  frequency: string;
  started: boolean;
};

export type DashboardFilters = {
  machine: string;
  workCentre: string;
  template: string;
  frequency: string;
  status: string;
};

export const emptyFilters: DashboardFilters = {
  machine: '', workCentre: '', template: '', frequency: '', status: '',
};

export function mapAdvancedRows(values: unknown[]): DashboardRow[] {
  const obligations = mapDashboardRows(values);
  const occurrences = new Set<string>();
  return obligations.map((row, index) => {
    const raw = values[index] as Record<string, unknown>;
    if (typeof raw.nominal_date !== 'string' || !isValidRange(raw.nominal_date, raw.nominal_date) ||
        typeof raw.schedule_version_id !== 'string' || !raw.schedule_version_id ||
        typeof raw.machine_name !== 'string' || !raw.machine_name ||
        typeof raw.template_name !== 'string' || !raw.template_name ||
        typeof raw.work_centre_name !== 'string' || !raw.work_centre_name ||
        !(raw.work_centre_id === null || typeof raw.work_centre_id === 'string') ||
        !(raw.completed_run_id === null || typeof raw.completed_run_id === 'string') ||
        typeof raw.frequency !== 'string' || !raw.frequency ||
        typeof raw.started !== 'boolean') {
      throw new Error('Invalid compliance reporting metadata');
    }
    const occurrence = JSON.stringify([raw.schedule_version_id, row.machine_id, row.occurrence_key]);
    if (occurrences.has(occurrence)) throw new Error('Duplicate compliance occurrence');
    occurrences.add(occurrence);
    return {
      ...row,
      nominal_date: raw.nominal_date, schedule_version_id: raw.schedule_version_id,
      machine_name: raw.machine_name, template_name: raw.template_name,
      work_centre_id: raw.work_centre_id, work_centre_name: raw.work_centre_name,
      completed_run_id: raw.completed_run_id, frequency: raw.frequency, started: raw.started,
    };
  });
}

export function dashboardStatus(row: DashboardRow, now: Date): string {
  if (row.status === 'outstanding' && Date.parse(row.due_at) < now.getTime()) {
    return row.started ? 'overdue' : 'missed';
  }
  return row.status;
}

export function statusDescription(status: string): string {
  switch (status) {
    case 'completed_on_time': return 'Completed on time';
    case 'completed_late': return 'Completed late';
    case 'outstanding': return 'Outstanding — not yet overdue';
    case 'overdue': return 'Overdue — inspection started';
    case 'missed': return 'Missed — overdue and never started';
    case 'excluded': return 'Excluded from required checks';
    case 'resolved': return 'Resolved — remains required';
    default: return status;
  }
}

export function filterDashboardRows(
  rows: readonly DashboardRow[], filters: DashboardFilters, now: Date,
): DashboardRow[] {
  return rows.filter((row) =>
    (!filters.machine || row.machine_id === filters.machine) &&
    (!filters.workCentre || (row.work_centre_id ?? 'unassigned') === filters.workCentre) &&
    (!filters.template || row.template_id === filters.template) &&
    (!filters.frequency || row.frequency === filters.frequency) &&
    (!filters.status || dashboardStatus(row, now) === filters.status ||
      (filters.status === 'all_outstanding' && row.status === 'outstanding') ||
      (filters.status === 'overdue' && dashboardStatus(row, now) === 'missed')),
  );
}

export function summarizeAdvanced(rows: readonly DashboardRow[], now: Date) {
  return {
    ...summarizeDashboard(rows, now),
    missed: rows.filter((row) => dashboardStatus(row, now) === 'missed').length,
  };
}

export function groupDashboardRows(
  rows: readonly DashboardRow[], key: 'machine' | 'workCentre' | 'date', now: Date,
) {
  const groups = new Map<string, { id: string; label: string; rows: DashboardRow[] }>();
  for (const row of rows) {
    const id = key === 'machine' ? row.machine_id : key === 'date' ? row.nominal_date : row.work_centre_id ?? 'unassigned';
    const label = key === 'machine' ? row.machine_name : key === 'date' ? row.nominal_date : row.work_centre_name;
    const group = groups.get(id) ?? { id, label, rows: [] };
    group.rows.push(row);
    groups.set(id, group);
  }
  return [...groups.values()].map((group) => ({
    id: group.id, label: group.label, ...summarizeAdvanced(group.rows, now),
  })).sort((a, b) => a.label.localeCompare(b.label));
}

export function londonDate(now: Date): string {
  return new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Europe/London', year: 'numeric', month: '2-digit', day: '2-digit',
  }).format(now);
}

function shiftDate(date: string, days: number): string {
  const value = new Date(`${date}T00:00:00Z`);
  value.setUTCDate(value.getUTCDate() + days);
  return value.toISOString().slice(0, 10);
}

export function presetRange(preset: string, now: Date): { from: string; to: string } {
  const today = londonDate(now);
  const day = new Date(`${today}T00:00:00Z`).getUTCDay();
  const monday = shiftDate(today, -((day + 6) % 7));
  if (preset === 'yesterday') return { from: shiftDate(today, -1), to: shiftDate(today, -1) };
  if (preset === 'this-week') return { from: monday, to: shiftDate(monday, 6) };
  if (preset === 'last-week') return { from: shiftDate(monday, -7), to: shiftDate(monday, -1) };
  if (preset === 'this-month') {
    const start = `${today.slice(0, 7)}-01`;
    const next = new Date(`${start}T00:00:00Z`);
    next.setUTCMonth(next.getUTCMonth() + 1);
    return { from: start, to: shiftDate(next.toISOString().slice(0, 10), -1) };
  }
  return { from: today, to: today };
}

export function isValidRange(from: string, to: string): boolean {
  const valid = (date: string) => /^\d{4}-\d{2}-\d{2}$/.test(date) &&
    Number.isFinite(Date.parse(`${date}T00:00:00Z`)) &&
    new Date(`${date}T00:00:00Z`).toISOString().slice(0, 10) === date;
  return valid(from) && valid(to) && to >= from &&
    Date.parse(`${to}T00:00:00Z`) - Date.parse(`${from}T00:00:00Z`) <= 365 * 86400000;
}
