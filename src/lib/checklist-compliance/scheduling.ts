// Machine Checklist System
// Scheduling calculations
// Development version

export type ChecklistFrequency =
  | "every_shift"
  | "daily"
  | "weekly"
  | "monthly"
  | "quarterly"
  | "biannual"
  | "annual";

export type ScheduleMode =
  | "fixed_schedule"
  | "previous_completion";

export const SCHEDULING_TIMEZONE = "Europe/London";

export interface ChecklistSchedule {
  templateId: string;
  frequency: ChecklistFrequency;
  mode: ScheduleMode;
  anchorDate: string;
  dueTime: string;
  operatingDays: number[];
  machineIds: string[];
}

function parseDate(date: string): Date {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(date)) {
    throw new Error("Invalid date format. Use YYYY-MM-DD.");
  }

  const result = new Date(`${date}T00:00:00Z`);

  if (
    Number.isNaN(result.getTime()) ||
    result.toISOString().slice(0, 10) !== date
  ) {
    throw new Error("Invalid calendar date.");
  }

  return result;
}

function formatDate(date: Date): string {
  return date.toISOString().slice(0, 10);
}

function addDays(date: string, days: number): string {
  const result = parseDate(date);
  result.setUTCDate(result.getUTCDate() + days);
  return formatDate(result);
}

function addMonths(date: string, months: number): string {
  const original = parseDate(date);

  const year = original.getUTCFullYear();
  const month = original.getUTCMonth();
  const day = original.getUTCDate();

  const target = new Date(Date.UTC(year, month + months, 1));

  const lastDay = new Date(
    Date.UTC(
      target.getUTCFullYear(),
      target.getUTCMonth() + 1,
      0
    )
  ).getUTCDate();

  target.setUTCDate(Math.min(day, lastDay));

  return formatDate(target);
}

export function calculateNextDueDate(
  frequency: ChecklistFrequency,
  fromDate: string
): string {

  switch (frequency) {

    case "daily":
      return addDays(fromDate, 1);

    case "weekly":
      return addDays(fromDate, 7);

    case "monthly":
      return addMonths(fromDate, 1);

    case "quarterly":
      return addMonths(fromDate, 3);

    case "biannual":
      return addMonths(fromDate, 6);

    case "annual":
      return addMonths(fromDate, 12);

    case "every_shift":
      throw new Error(
        "Every-shift scheduling requires a configured shift calendar."
      );

    default:
      throw new Error("Unsupported checklist frequency.");
  }
}

export function isOperatingDay(
  date: string,
  operatingDays: number[] = [1, 2, 3, 4, 5]
): boolean {

  const parsed = parseDate(date);

  // Convert Sunday from 0 to 7
  const day = parsed.getUTCDay() || 7;

  return operatingDays.includes(day);
}
// Calculate the next due date from the previous completion.
// Fixed schedules use the original anchor and occurrence number.
// Previous-completion schedules use the actual completion date.

export function calculateScheduledDueDate(
  frequency: ChecklistFrequency,
  mode: ScheduleMode,
  anchorDate: string,
  occurrenceNumber: number,
  previousCompletionDate?: string
): string {

  if (
    !Number.isInteger(occurrenceNumber) ||
    occurrenceNumber < 1
  ) {
    throw new Error("Occurrence number must be at least 1.");
  }

  if (frequency === "every_shift") {
    throw new Error(
      "Every-shift scheduling requires a configured shift calendar."
    );
  }

  if (mode === "previous_completion") {
    // First occurrence uses the configured anchor date.
    if (occurrenceNumber === 1) {
      return anchorDate;
    }

    // An incomplete check must not create another obligation.
    if (!previousCompletionDate) {
      throw new Error(
        "Previous check must be completed before scheduling the next."
      );
    }

    return calculateNextDueDate(
      frequency,
      previousCompletionDate
    );
  }

  // Fixed schedules always calculate from the original anchor.
  if (frequency === "daily" || frequency === "weekly") {
    const interval = frequency === "daily" ? 1 : 7;

    return addDays(
      anchorDate,
      (occurrenceNumber - 1) * interval
    );
  }

  const months: Record<string, number> = {
    monthly: 1,
    quarterly: 3,
    biannual: 6,
    annual: 12
  };

  return addMonths(
    anchorDate,
    (occurrenceNumber - 1) * months[frequency]
  );
}
