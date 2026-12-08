import { strict as assert } from "node:assert";
import { test } from "node:test";

import {
  generateObligations,
  generateScheduledObligations,
  isOverdue,
  completeObligation
} from "./obligations";

const expectedChecks = [
  {
    templateId: "checklist-1",
    machineId: "machine-1",
    occurrenceKey: "checklist-1:machine-1:2026-12-07",
    dueAt: "2026-12-07T09:00:00Z"
  },
  {
    templateId: "checklist-1",
    machineId: "machine-1",
    occurrenceKey: "checklist-1:machine-1:2026-12-08",
    dueAt: "2026-12-08T09:00:00Z"
  }
];

test("Creates obligations for checks never started", () => {
  const result = generateObligations(expectedChecks);

  assert.equal(result.length, 2);
  assert.equal(result[0].status, "outstanding");
  assert.equal(result[1].status, "outstanding");
});

test("Does not duplicate existing obligations", () => {
  const first = generateObligations(expectedChecks);
  const second = generateObligations(expectedChecks, first);

  assert.equal(second.length, 2);
});

test("Preserves completed checklist history", () => {
  const existing = generateObligations(expectedChecks);

  existing[0] = completeObligation(
    existing[0],
    "2026-12-07T08:30:00Z"
  );

  const result = generateObligations(expectedChecks, existing);

  assert.equal(result[0].status, "completed_on_time");
});

test("Identifies overdue checks", () => {
  const obligations = generateObligations(expectedChecks);

  assert.equal(
    isOverdue(
      obligations[0],
      new Date("2026-12-08T12:00:00Z")
    ),
    true
  );
});

test("Records late completion", () => {
  const obligations = generateObligations(expectedChecks);

  const completed = completeObligation(
    obligations[0],
    "2026-12-07T10:00:00Z"
  );

  assert.equal(completed.status, "completed_late");
});

test("Completion exactly at deadline is on time", () => {
  const obligations = generateObligations(expectedChecks);

  const completed = completeObligation(
    obligations[0],
    obligations[0].dueAt
  );

  assert.equal(completed.status, "completed_on_time");
});
test("Fixed schedules continue after a missed check", () => {
  const existing = generateObligations([expectedChecks[0]]);

  const result = generateScheduledObligations(
    expectedChecks,
    existing,
    "fixed_schedule"
  );

  assert.equal(result.length, 2);
});

test("Previous-completion schedules wait for completion", () => {
  const existing = generateObligations([expectedChecks[0]]);

  const result = generateScheduledObligations(
    expectedChecks,
    existing,
    "previous_completion"
  );

  assert.equal(result.length, 1);
  assert.equal(result[0].status, "outstanding");
});

test("Previous-completion schedules allow the next check after completion", () => {
  const existing = generateObligations([expectedChecks[0]]);

  existing[0] = completeObligation(
    existing[0],
    "2026-12-07T10:00:00Z"
  );

  const result = generateScheduledObligations(
    expectedChecks,
    existing,
    "previous_completion"
  );

  assert.equal(result.length, 2);
  assert.equal(result[0].status, "completed_late");
  assert.equal(result[1].status, "outstanding");
});
