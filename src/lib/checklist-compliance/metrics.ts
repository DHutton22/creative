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
