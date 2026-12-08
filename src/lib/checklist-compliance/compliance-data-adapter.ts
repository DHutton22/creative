/** Read-only adapter for a future trusted server data layer. No Supabase client. */
export type PersistedObligation = {
  id: string;
  template_id: string;
  machine_id: string;
  occurrence_key: string;
  due_at: string;
  status: 'outstanding' | 'completed_on_time' | 'completed_late' | 'excluded' | 'resolved';
  completed_at: string | null;
};
export type DashboardObligation = {
  id: string;
  templateId: string;
  machineId: string;
  occurrenceKey: string;
  dueAt: string;
  completedAt: string | null;
  status: PersistedObligation['status'];
};
export function mapPersistedObligations(rows: readonly PersistedObligation[]): DashboardObligation[] {
  const keys = new Set<string>();
  return rows.map(row => {
    if (!row.id || !row.template_id || !row.machine_id || !row.occurrence_key) throw new Error('Incomplete obligation row');
    if (!Number.isFinite(Date.parse(row.due_at))) throw new Error('Invalid due date');
    if (keys.has(row.occurrence_key)) throw new Error(`Duplicate obligation key: ${row.occurrence_key}`);
    keys.add(row.occurrence_key);
    return { id: row.id, templateId: row.template_id, machineId: row.machine_id, occurrenceKey: row.occurrence_key, dueAt: row.due_at, completedAt: row.completed_at, status: row.status };
  });
}
export function summarizePersistedObligations(rows: readonly PersistedObligation[], now: Date) {
  const mapped = mapPersistedObligations(rows);
  const required = mapped.filter(x => x.status !== 'excluded');
  const onTime = required.filter(x => x.status === 'completed_on_time').length;
  const late = required.filter(x => x.status === 'completed_late').length;
  const dueAlready = required.filter(x => Date.parse(x.dueAt) <= now.getTime());
  const overdue = dueAlready.filter(x => x.status === 'outstanding').length;
  const ratio = (numerator: number, denominator: number) => denominator ? Math.round(numerator / denominator * 100) : null;
  return {
    required: required.length,
    excluded: mapped.length - required.length,
    completedOnTime: onTime,
    completedLate: late,
    overdue,
    scheduledLater: required.filter(x => x.status === 'outstanding' && Date.parse(x.dueAt) > now.getTime()).length,
    onTimeCompliance: ratio(onTime, dueAlready.length),
    overallCompletion: ratio(dueAlready.filter(x => x.status === 'completed_on_time' || x.status === 'completed_late').length, dueAlready.length),
    denominator: 'due-already'
  };
}
