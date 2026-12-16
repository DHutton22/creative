import {
  mapDashboardRows,
  summarizeDashboard,
  type ApiObligation,
} from './dashboard-records';

export type PersistedObligation = ApiObligation;

export interface ObligationReader {
  readObligations(options: {
    limit: number;
    machineId?: string;
  }): Promise<PersistedObligation[]>;
}

export function validateRows(
  rows: readonly PersistedObligation[],
): PersistedObligation[] {
  return mapDashboardRows([...rows]);
}

export function complianceSummary(
  rows: readonly PersistedObligation[],
  now: Date,
) {
  return summarizeDashboard(validateRows(rows), now);
}
