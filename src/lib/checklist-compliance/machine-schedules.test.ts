import { strict as assert } from "node:assert";
import { test } from "node:test";

import {
  getApplicableMachines,
  isMachineAssigned,
  type MachineAssignment
} from "./machine-schedules";

const assignments: MachineAssignment[] = [
  {
    templateId: "daily-press-check",
    machineId: "press-1",
    effectiveFrom: "2026-12-01"
  },
  {
    templateId: "daily-press-check",
    machineId: "press-2",
    effectiveFrom: "2026-12-01",
    effectiveUntil: "2026-12-31"
  },
  {
    templateId: "cnc-check",
    machineId: "cnc-1",
    effectiveFrom: "2026-12-01"
  }
];

test("Only explicitly assigned machines are included", () => {
  const result = getApplicableMachines(
    "daily-press-check",
    "2026-12-08",
    assignments
  );

  assert.deepEqual(result, ["press-1", "press-2"]);
});

test("Unassigned machines are excluded", () => {
  assert.equal(
    isMachineAssigned(
      "daily-press-check",
      "cnc-1",
      "2026-12-08",
      assignments
    ),
    false
  );
});

test("Assignments respect effective dates", () => {
  assert.deepEqual(
    getApplicableMachines(
      "daily-press-check",
      "2026-11-30",
      assignments
    ),
    []
  );

  assert.deepEqual(
    getApplicableMachines(
      "daily-press-check",
      "2027-01-01",
      assignments
    ),
    ["press-1"]
  );
});

test("Duplicate assignments do not duplicate machines", () => {
  const duplicates = [...assignments, assignments[0]];

  const result = getApplicableMachines(
    "daily-press-check",
    "2026-12-08",
    duplicates
  );

  assert.equal(result.length, 2);
});

test("Generic templates require explicit assignments", () => {
  assert.deepEqual(
    getApplicableMachines(
      "generic-checklist",
      "2026-12-08",
      assignments
    ),
    []
  );
});
