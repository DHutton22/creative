// Machine Checklist System
// Expected checklist obligation tracking
// Development version - no database connection

export type ObligationStatus =
  | "outstanding"
  | "completed_on_time"
  | "completed_late"
  | "excluded"
  | "resolved";

export interface ChecklistObligation {
  id: string;
  templateId: string;
  machineId: string;
  occurrenceKey: string;
  dueAt: string;
  status: ObligationStatus;
  completedAt: string | null;
}

export interface ExpectedCheck {
  templateId: string;
  machineId: string;
  occurrenceKey: string;
  dueAt: string;
}

// Create one record for each required checklist occurrence.
// Preserve existing records and avoid duplicates.
export function generateObligations(
  expectedChecks: ExpectedCheck[],
  existingObligations: ChecklistObligation[] = []
): ChecklistObligation[] {

  const obligations = new Map<string, ChecklistObligation>();

  // Preserve existing checklist history.
  for (const obligation of existingObligations) {
    obligations.set(obligation.occurrenceKey, { ...obligation });
  }

  // Add only checks that have not already been recorded.
  for (const expected of expectedChecks) {

    if (obligations.has(expected.occurrenceKey)) {
      continue;
    }

    obligations.set(expected.occurrenceKey, {
      id: expected.occurrenceKey,
      templateId: expected.templateId,
      machineId: expected.machineId,
      occurrenceKey: expected.occurrenceKey,
      dueAt: expected.dueAt,
      status: "outstanding",
      completedAt: null
    });
  }

  return Array.from(obligations.values());
}

// Determine whether an incomplete check is overdue.
export function isOverdue(
  obligation: ChecklistObligation,
  now: Date = new Date()
): boolean {

  if (obligation.status !== "outstanding") {
    return false;
  }

  return new Date(obligation.dueAt).getTime() <= now.getTime();
}

// Record checklist completion.
export function completeObligation(
  obligation: ChecklistObligation,
  completedAt: string
): ChecklistObligation {

  if (obligation.status !== "outstanding") {
    throw new Error("This obligation is not outstanding.");
  }

  const completionTime = new Date(completedAt).getTime();
  const dueTime = new Date(obligation.dueAt).getTime();

  if (!Number.isFinite(completionTime) || !Number.isFinite(dueTime)) {
    throw new Error("Invalid completion or due date.");
  }

  return {
    ...obligation,
    completedAt,
    status:
      completionTime <= dueTime
        ? "completed_on_time"
        : "completed_late"
  };
}
// Generate obligations according to the scheduling mode.
// Previous-completion schedules must have only one open
// obligation for each checklist and machine.

export function generateScheduledObligations(
  expectedChecks: ExpectedCheck[],
  existingObligations: ChecklistObligation[],
  mode: "fixed_schedule" | "previous_completion"
): ChecklistObligation[] {

  if (mode === "fixed_schedule") {
    return generateObligations(
      expectedChecks,
      existingObligations
    );
  }

  const result = generateObligations(
    [],
    existingObligations
  );

  for (const expected of expectedChecks) {

    // Check whether this occurrence already exists.
    const alreadyExists = result.some(
      item => item.occurrenceKey === expected.occurrenceKey
    );

    if (alreadyExists) {
      continue;
    }

    // Prevent another obligation being generated
    // while an earlier one remains incomplete.
    const hasOpenObligation = result.some(
      item =>
        item.templateId === expected.templateId &&
        item.machineId === expected.machineId &&
        item.status === "outstanding"
    );

    if (hasOpenObligation) {
      continue;
    }

    result.push({
      id: expected.occurrenceKey,
      templateId: expected.templateId,
      machineId: expected.machineId,
      occurrenceKey: expected.occurrenceKey,
      dueAt: expected.dueAt,
      status: "outstanding",
      completedAt: null
    });
  }

  return result;
}
