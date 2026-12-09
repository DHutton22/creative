/** Read-only data boundary. Does not initialize Supabase or mutate checklist records. */
export type PersistedObligation = {
  id: string; template_id: string; machine_id: string; occurrence_key: string;
  due_at: string; status: 'outstanding'|'completed_on_time'|'completed_late'|'excluded'|'resolved';
  completed_at: string|null;
};
export interface ObligationReader {
  readObligations(options: { limit: number; machineId?: string }): Promise<PersistedObligation[]>;
}
export function validateRows(rows: readonly PersistedObligation[]): PersistedObligation[] {
  const seen = new Set<string>();
  return rows.map(row => {
    if (!row.id || !row.occurrence_key || !row.template_id || !row.machine_id) throw new Error('Incomplete obligation');
    if (!Number.isFinite(Date.parse(row.due_at))) throw new Error('Invalid due date');
    if (seen.has(row.occurrence_key)) throw new Error('Duplicate occurrence key');
    seen.add(row.occurrence_key);
    return { ...row };
  });
}
export function complianceSummary(rows: readonly PersistedObligation[], now: Date) {
  const valid = validateRows(rows);
  const required = valid.filter(x => x.status !== 'excluded');
  const due = required.filter(x => Date.parse(x.due_at) <= now.getTime());
  const completedOnTime = due.filter(x => x.status === 'completed_on_time').length;
  const completedLate = due.filter(x => x.status === 'completed_late').length;
  const pct = (n: number, d: number) => d ? Math.round(n / d * 100) : null;
  return {
    required: required.length,
    dueAlready: due.length,
    scheduledLater: required.length - due.length,
    completedOnTime,
    completedLate,
    overdue: due.filter(x => x.status === 'outstanding').length,
    resolved: due.filter(x => x.status === 'resolved').length,
    excluded: valid.length - required.length,
    onTimeCompliance: pct(completedOnTime, due.length),
    overallCompletion: pct(completedOnTime + completedLate, due.length),
  };
}
