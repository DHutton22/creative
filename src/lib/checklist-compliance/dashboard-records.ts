/** Read-only projection from approved compliance API rows. No network or database writes. */
export type ComplianceStatus = 'outstanding'|'completed_on_time'|'completed_late'|'excluded'|'resolved';
export type ApiObligation = {
  id: string; template_id: string; machine_id: string; occurrence_key: string;
  due_at: string; status: ComplianceStatus; completed_at: string | null;
  template_name?: string | null; machine_name?: string | null; work_centre_name?: string | null;
  frequency?: string | null; completed_run_id?: string | null;
};
export type DashboardRow = {
  id: string; checklist: string; machine: string; workCentre: string; frequency: string;
  period: string; due: string; completed: string | null; runId: string | null;
  status: ComplianceStatus;
};
const allowed = new Set<ComplianceStatus>(['outstanding','completed_on_time','completed_late','excluded','resolved']);
export function mapDashboardRows(rows: readonly ApiObligation[]): DashboardRow[] {
  const seen = new Set<string>();
  return rows.map(row => {
    if (!row.id || !row.occurrence_key || !row.template_id || !row.machine_id || !allowed.has(row.status)) {
      throw new Error('Invalid compliance obligation');
    }
    if (!Number.isFinite(Date.parse(row.due_at))) throw new Error('Invalid due date');
    if (row.completed_at !== null && !Number.isFinite(Date.parse(row.completed_at))) throw new Error('Invalid completion date');
    if (seen.has(row.id)) throw new Error('Duplicate obligation ID');
    seen.add(row.id);
    return {
      id: row.id,
      checklist: row.template_name || row.template_id,
      machine: row.machine_name || row.machine_id,
      workCentre: row.work_centre_name || 'Unassigned',
      frequency: row.frequency || 'Not supplied',
      period: row.occurrence_key,
      due: row.due_at,
      completed: row.completed_at,
      runId: row.completed_run_id ?? null,
      status: row.status,
    };
  });
}
export function summarizeDashboard(rows: readonly DashboardRow[], now: Date) {
  const required = rows.filter(row => row.status !== 'excluded');
  const due = required.filter(row => Date.parse(row.due) <= now.getTime());
  const onTime = due.filter(row => row.status === 'completed_on_time').length;
  const late = due.filter(row => row.status === 'completed_late').length;
  const pct = (num: number, den: number) => den ? Math.round(num / den * 100) : null;
  return {
    required: required.length,
    dueAlready: due.length,
    scheduledLater: required.length - due.length,
    completedOnTime: onTime,
    completedLate: late,
    overdue: due.filter(row => row.status === 'outstanding').length,
    resolved: due.filter(row => row.status === 'resolved').length,
    excluded: rows.length - required.length,
    onTimeCompliance: pct(onTime, due.length),
    overallCompletion: pct(onTime + late, due.length),
  };
}
