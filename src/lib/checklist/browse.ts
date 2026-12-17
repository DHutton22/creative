export function matchesSearch(query: string, ...values: (string | null | undefined)[]): boolean {
  const term = query.trim().toLocaleLowerCase();
  return !term || values.some((value) => value?.toLocaleLowerCase().includes(term));
}

export function availableWorkCentre(saved: string | null, centres: { id: string }[]): string | null {
  return saved && centres.some((centre) => centre.id === saved) ? saved : null;
}

export function matchesCompletionDate(
  completedAt: string | null,
  from: string,
  to: string,
): boolean {
  if (!from && !to) return true;
  if (!completedAt) return false;
  const date = new Date(completedAt);
  if (Number.isNaN(date.getTime())) return false;
  const localDate = [
    date.getFullYear(),
    String(date.getMonth() + 1).padStart(2, "0"),
    String(date.getDate()).padStart(2, "0"),
  ].join("-");
  return (!from || localDate >= from) && (!to || localDate <= to);
}

export function filterRunsByScope<T extends {
  work_centre_id: string | null;
  machine_id: string | null;
  compliance_status: string;
  started_at: string;
}>(
  rows: readonly T[],
  filters: { centre: string; machine: string; status: string; from: string; to: string },
): T[] {
  return rows.filter(row =>
    (!filters.centre || (row.work_centre_id ?? "unknown") === filters.centre) &&
    (!filters.machine || row.machine_id === filters.machine) &&
    (!filters.status || row.compliance_status === filters.status) &&
    matchesCompletionDate(row.started_at, filters.from, filters.to));
}

export function maintenanceTaskPriority(status: string): number {
  return status === "overdue" ? 0 : status === "due" ? 1 : status === "upcoming" ? 2 : 3;
}
