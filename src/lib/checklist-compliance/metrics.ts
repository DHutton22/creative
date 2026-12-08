import {
  type ChecklistObligation,
  isOverdue
} from "./obligations";

export interface ComplianceMetrics {
  required: number;
  completedOnTime: number;
  completedLate: number;
  completedTotal: number;
  outstanding: number;
  overdue: number;
  excluded: number;
  resolved: number;
  onTimeCompliance: number | null;
  overallCompletion: number | null;
}

export function calculateComplianceMetrics(
  obligations: ChecklistObligation[],
  now: Date = new Date()
): ComplianceMetrics {

  const result: ComplianceMetrics = {
    required: 0,
    completedOnTime: 0,
    completedLate: 0,
    completedTotal: 0,
    outstanding: 0,
    overdue: 0,
    excluded: 0,
    resolved: 0,
    onTimeCompliance: null,
    overallCompletion: null
  };

  for (const obligation of obligations) {

    if (obligation.status === "excluded") {
      result.excluded++;
      continue;
    }

    result.required++;

    switch (obligation.status) {

      case "completed_on_time":
        result.completedOnTime++;
        result.completedTotal++;
        break;

      case "completed_late":
        result.completedLate++;
        result.completedTotal++;
        break;

      case "resolved":
        result.resolved++;
        break;

      case "outstanding":
        if (isOverdue(obligation, now)) {
          result.overdue++;
        } else {
          result.outstanding++;
        }
        break;
    }
  }

  if (result.required > 0) {
    result.onTimeCompliance = Math.round(
      (result.completedOnTime / result.required) * 100
    );

    result.overallCompletion = Math.round(
      (result.completedTotal / result.required) * 100
    );
  }

  return result;
}
// Daily checklist compliance calculations

export interface DailyComplianceMetrics {
  dueToday: number;
  completedToday: number;
  overdueToday: number;
  scheduledLaterToday: number;
  historicalOverdue: number;
  excludedToday: number;
}

function londonDate(instant: Date): string {
  return new Intl.DateTimeFormat("en-CA", {
    timeZone: "Europe/London",
    year: "numeric",
    month: "2-digit",
    day: "2-digit"
  }).format(instant);
}

export function calculateDailyCompliance(
  obligations: ChecklistObligation[],
  now: Date = new Date()
): DailyComplianceMetrics {

  const today = londonDate(now);

  const result: DailyComplianceMetrics = {
    dueToday: 0,
    completedToday: 0,
    overdueToday: 0,
    scheduledLaterToday: 0,
    historicalOverdue: 0,
    excludedToday: 0
  };

  for (const obligation of obligations) {

    const dueTime = new Date(obligation.dueAt);
    const dueDate = londonDate(dueTime);

    const isCompleted =
      obligation.status === "completed_on_time" ||
      obligation.status === "completed_late";

    // Count all completions today, regardless of original due date.
    if (isCompleted && obligation.completedAt) {
      const completionDate = londonDate(
        new Date(obligation.completedAt)
      );

      if (completionDate === today) {
        result.completedToday++;
      }
    }

    // Count exclusions separately.
    if (obligation.status === "excluded") {
      if (dueDate === today) {
        result.excludedToday++;
      }
      continue;
    }

    if (dueDate === today) {
      result.dueToday++;

      if (obligation.status === "outstanding") {
        if (isOverdue(obligation, now)) {
          result.overdueToday++;
        } else {
          result.scheduledLaterToday++;
        }
      }
    }

    // Keep earlier missed checks visible.
    if (
      dueDate < today &&
      obligation.status === "outstanding" &&
      isOverdue(obligation, now)
    ) {
      result.historicalOverdue++;
    }
  }

  return result;
}
