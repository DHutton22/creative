import { strict as assert } from "node:assert";
import { test } from "node:test";

import { calculateScheduledDueDate } from "./scheduling";

import {
  generateScheduledObligations,
  completeObligation,
  isOverdue,
  type ExpectedCheck
} from "./obligations";

import { calculateComplianceMetrics } from "./metrics";

const templateId = "monthly-inspection";
const machineId = "press-01";

function expectedCheck(
  occurrenceNumber: number
): ExpectedCheck {

  const dueDate = calculateScheduledDueDate(
    "monthly",
    "fixed_schedule",
    "2027-01-31",
    occurrenceNumber
  );

  return {
    templateId,
    machineId,
    occurrenceKey: `${templateId}:${machineId}:${dueDate}`,
    dueAt: `${dueDate}T09:00:00Z`
  };
}

test("Missed monthly checks remain overdue", () => {

  const expected = [
    expectedCheck(1),
    expectedCheck(2),
    expectedCheck(3)
  ];

  const obligations = generateScheduledObligations(
    expected,
    [],
    "fixed_schedule"
  );

  const now = new Date("2027-03-15T12:00:00Z");

  const metrics = calculateComplianceMetrics(
    obligations,
    now
  );

  assert.equal(obligations.length, 3);

  assert.equal(metrics.overdue, 2);

  assert.equal(metrics.outstanding, 1);

  assert.equal(metrics.onTimeCompliance, 0);

  assert.equal(metrics.overallCompletion, 0);
});

test("Late completion preserves history and future checks", () => {

  const expected = [
    expectedCheck(1),
    expectedCheck(2),
    expectedCheck(3)
  ];

  const obligations = generateScheduledObligations(
    expected,
    [],
    "fixed_schedule"
  );

  obligations[0] = completeObligation(
    obligations[0],
    "2027-02-05T10:00:00Z"
  );

  const now = new Date("2027-03-15T12:00:00Z");

  const metrics = calculateComplianceMetrics(
    obligations,
    now
  );

  assert.equal(obligations.length, 3);

  assert.equal(metrics.completedLate, 1);

  assert.equal(metrics.overdue, 1);

  assert.equal(metrics.outstanding, 1);

  assert.equal(metrics.onTimeCompliance, 0);

  assert.equal(metrics.overallCompletion, 33);

  assert.equal(isOverdue(obligations[0], now), false);
});

test("Repeated generation does not duplicate obligations", () => {

  const expected = [
    expectedCheck(1),
    expectedCheck(2),
    expectedCheck(3)
  ];

  const first = generateScheduledObligations(
    expected,
    [],
    "fixed_schedule"
  );

  const second = generateScheduledObligations(
    expected,
    first,
    "fixed_schedule"
  );

  assert.equal(first.length, 3);

  assert.equal(second.length, 3);

  assert.equal(
    new Set(second.map(item => item.occurrenceKey)).size,
    3
  );
});
