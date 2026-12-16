export type ObligationStatus =
  | 'outstanding'
  | 'completed_on_time'
  | 'completed_late'
  | 'excluded'
  | 'resolved';

export type ApiObligation = {
  id: string;
  template_id: string;
  machine_id: string;
  occurrence_key: string;
  due_at: string;
  status: ObligationStatus;
  completed_at: string | null;
};

export type Obligation = ApiObligation;

function isObligationStatus(value: unknown): value is ObligationStatus {
  return value === 'outstanding' ||
    value === 'completed_on_time' ||
    value === 'completed_late' ||
    value === 'excluded' ||
    value === 'resolved';
}

export function mapDashboardRows(rows: unknown[]): Obligation[] {
  const seen = new Set<string>();

  return rows.map((value) => {
    if (!value || typeof value !== 'object') {
      throw new Error('Invalid compliance obligation');
    }

    const row = value as Record<string, unknown>;
    if (
      typeof row.id !== 'string' ||
      typeof row.template_id !== 'string' ||
      typeof row.machine_id !== 'string' ||
      typeof row.occurrence_key !== 'string' ||
      !row.id ||
      !row.template_id ||
      !row.machine_id ||
      !row.occurrence_key
    ) {
      throw new Error('Incomplete compliance obligation');
    }
    if (seen.has(row.id)) {
      throw new Error('Duplicate compliance occurrence');
    }
    seen.add(row.id);

    if (
      typeof row.due_at !== 'string' ||
      !Number.isFinite(Date.parse(row.due_at)) ||
      !isObligationStatus(row.status)
    ) {
      throw new Error('Invalid compliance obligation');
    }
    if (
      row.completed_at !== null &&
      (typeof row.completed_at !== 'string' ||
        !Number.isFinite(Date.parse(row.completed_at)))
    ) {
      throw new Error('Invalid completion date');
    }

    return {
      id: row.id,
      template_id: row.template_id,
      machine_id: row.machine_id,
      occurrence_key: row.occurrence_key,
      due_at: row.due_at,
      status: row.status,
      completed_at: row.completed_at,
    };
  });
}

export function summarizeDashboard(
  rows: readonly Obligation[],
  now = new Date(),
) {
  const required = rows.filter((row) => row.status !== 'excluded');
  const due = required.filter(
    (row) => Date.parse(row.due_at) <= now.getTime(),
  );
  const dueCompletedOnTime = due.filter(
    (row) => row.status === 'completed_on_time',
  ).length;
  const dueCompletedLate = due.filter(
    (row) => row.status === 'completed_late',
  ).length;
  const percent = (numerator: number, denominator: number) =>
    denominator ? Math.round((numerator / denominator) * 100) : null;

  return {
    required: required.length,
    dueAlready: due.length,
    scheduledLater: required.length - due.length,
    completedOnTime: required.filter((row) => row.status === 'completed_on_time').length,
    completedLate: required.filter((row) => row.status === 'completed_late').length,
    outstanding: required.filter((row) => row.status === 'outstanding').length,
    overdue: required.filter(
      (row) => row.status === 'outstanding' && Date.parse(row.due_at) < now.getTime(),
    ).length,
    resolved: required.filter((row) => row.status === 'resolved').length,
    excluded: rows.length - required.length,
    onTimeCompliance: percent(dueCompletedOnTime, due.length),
    overallCompletion: percent(dueCompletedOnTime + dueCompletedLate, due.length),
  };
}

export const summarize = summarizeDashboard;
