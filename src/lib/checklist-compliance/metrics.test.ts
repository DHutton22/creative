import { strict as assert } from "node:assert";
import { test } from "node:test";

import {
  calculateComplianceMetrics,
  calculateDailyCompliance
} from "./metrics";
import type { ChecklistObligation } from "./obligations";

function makeCheck(
  id: string,
  status: ChecklistObligation["status"],
  dueAt = "2026-12-07T09:00:00Z"
): ChecklistObligation {
  return {
    id,
    templateId: "checklist-1",
    machineId: "machine-1",
    occurrenceKey: id,
    dueAt,
    status,
    completedAt: null
  };
}

test("Calculates on-time and overall completion", () => {
  const checks = [
    ...Array.from({ length: 7 }, (_, i) =>
      makeCheck(`on-time-${i}`, "completed_on_time")
    ),
    ...Array.from({ length: 2 }, (_, i) =>
      makeCheck(`late-${i}`, "completed_late")
    ),
    makeCheck("missed", "outstanding")
  ];

  const result = calculateComplianceMetrics(
    checks,
    new Date("2026-12-08T12:00:00Z")
  );

  assert.equal(result.required, 10);
  assert.equal(result.completedOnTime, 7);
  assert.equal(result.completedLate, 2);
  assert.equal(result.overdue, 1);
  assert.equal(result.onTimeCompliance, 70);
  assert.equal(result.overallCompletion, 90);
});

test("Excludes formally excluded checks from compliance", () => {
  const checks = [
    makeCheck("completed", "completed_on_time"),
    makeCheck("excluded", "excluded")
  ];

  const result = calculateComplianceMetrics(checks);

  assert.equal(result.required, 1);
  assert.equal(result.excluded, 1);
  assert.equal(result.onTimeCompliance, 100);
});

test("Keeps resolved checks in the denominator", () => {
  const checks = [
    makeCheck("completed", "completed_on_time"),
    makeCheck("resolved", "resolved")
  ];

  const result = calculateComplianceMetrics(checks);

  assert.equal(result.required, 2);
  assert.equal(result.resolved, 1);
  assert.equal(result.overallCompletion, 50);
});

test("Distinguishes outstanding from overdue", () => {
  const checks = [
    makeCheck("overdue", "outstanding", "2026-12-07T09:00:00Z"),
    makeCheck("upcoming", "outstanding", "2026-12-09T09:00:00Z")
  ];

  const result = calculateComplianceMetrics(
    checks,
    new Date("2026-12-08T12:00:00Z")
  );

  assert.equal(result.overdue, 1);
  assert.equal(result.outstanding, 1);
});

test("Returns null when no checks are required", () => {
  const result = calculateComplianceMetrics([
    makeCheck("excluded", "excluded")
  ]);

  assert.equal(result.required, 0);
  assert.equal(result.onTimeCompliance, null);
  assert.equal(result.overallCompletion, null);
});
test("Separates overdue checks from checks due later today", () => {
  const now = new Date("2026-12-08T12:00:00Z");

  const checks = [
    makeCheck("overdue", "outstanding", "2026-12-08T09:00:00Z"),
    makeCheck("later", "outstanding", "2026-12-08T16:00:00Z")
  ];

  const result = calculateDailyCompliance(checks, now);

  assert.equal(result.dueToday, 2);
  assert.equal(result.overdueToday, 1);
  assert.equal(result.scheduledLaterToday, 1);
});

test("Counts yesterday's check completed today", () => {
  const now = new Date("2026-12-08T12:00:00Z");

  const check = makeCheck(
    "completed-late",
    "completed_late",
    "2026-12-07T09:00:00Z"
  );

  check.completedAt = "2026-12-08T10:00:00Z";

  const result = calculateDailyCompliance([check], now);

  assert.equal(result.completedToday, 1);
  assert.equal(result.dueToday, 0);
});

test("Keeps historical overdue checks visible", () => {
  const now = new Date("2026-12-08T12:00:00Z");

  const checks = [
    makeCheck("missed-yesterday", "outstanding", "2026-12-07T09:00:00Z"),
    makeCheck("missed-today", "outstanding", "2026-12-08T09:00:00Z")
  ];

  const result = calculateDailyCompliance(checks, now);

  assert.equal(result.historicalOverdue, 1);
  assert.equal(result.overdueToday, 1);
});

test("Excludes formally excluded checks from today's required total", () => {
  const now = new Date("2026-12-08T12:00:00Z");

  const checks = [
    makeCheck("required", "outstanding", "2026-12-08T09:00:00Z"),
    makeCheck("excluded", "excluded", "2026-12-08T10:00:00Z")
  ];

  const result = calculateDailyCompliance(checks, now);

  assert.equal(result.dueToday, 1);
  assert.equal(result.excludedToday, 1);
});

test("Uses London local date across midnight", () => {
  const now = new Date("2026-07-01T23:30:00Z");

  const check = makeCheck(
    "london-today",
    "outstanding",
    "2026-07-01T23:15:00Z"
  );

  const result = calculateDailyCompliance([check], now);

  assert.equal(result.dueToday, 1);
  assert.equal(result.overdueToday, 1);
});
