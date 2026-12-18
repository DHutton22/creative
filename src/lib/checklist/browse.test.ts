import assert from "node:assert/strict";
import test from "node:test";
import { availableWorkCentre, filterRunsByScope, maintenanceTaskPriority, matchesCompletionDate, matchesSearch } from "./browse.ts";

test("a remembered work centre is restored only if it remains visible", () => {
  assert.equal(availableWorkCentre("north", [{ id: "north" }, { id: "south" }]), "north");
  assert.equal(availableWorkCentre("north", [{ id: "south" }]), null);
  assert.equal(availableWorkCentre(null, [{ id: "south" }]), null);
});

test("searches equipment and checklist fields case-insensitively without hiding empty queries", () => {
  assert.equal(matchesSearch("  PRESS ", "Press 1", "Production"), true);
  assert.equal(matchesSearch("north", null, "North Hall"), true);
  assert.equal(matchesSearch("drill", "Press 1"), false);
  assert.equal(matchesSearch(" ", null), true);
});

test("completion date filters use the recorded completion, not the machine's current location", () => {
  const date = new Date(2026, 11, 17, 12).toISOString();
  assert.equal(matchesCompletionDate(date, "2026-12-17", "2026-12-17"), true);
  assert.equal(matchesCompletionDate(date, "2026-12-18", ""), false);
  assert.equal(matchesCompletionDate(null, "2026-12-17", ""), false);
  assert.equal(matchesCompletionDate("invalid", "", "2026-12-17"), false);
});

test("outstanding maintenance tasks are prioritised without changing status", () => {
  assert.ok(maintenanceTaskPriority("overdue") < maintenanceTaskPriority("due"));
  assert.ok(maintenanceTaskPriority("due") < maintenanceTaskPriority("upcoming"));
  assert.ok(maintenanceTaskPriority("upcoming") < maintenanceTaskPriority("completed"));
});

test("run filters compose using recorded work centre and local start date", () => {
  const rows = [
    { id: 1, work_centre_id: "north", machine_id: "m1", compliance_status: "overdue", started_at: new Date(2026, 11, 17, 12).toISOString() },
    { id: 2, work_centre_id: null, machine_id: "m1", compliance_status: "overdue", started_at: new Date(2026, 11, 17, 12).toISOString() },
    { id: 3, work_centre_id: "north", machine_id: "m2", compliance_status: "completed", started_at: new Date(2026, 11, 18, 12).toISOString() },
  ];
  assert.deepEqual(filterRunsByScope(rows, { centre: "north", machine: "m1", status: "overdue", from: "2026-12-17", to: "2026-12-17" }).map(row => row.id), [1]);
  assert.deepEqual(filterRunsByScope(rows, { centre: "unknown", machine: "", status: "", from: "", to: "" }).map(row => row.id), [2]);
  assert.equal(filterRunsByScope(rows, { centre: "", machine: "", status: "", from: "2026-12-19", to: "" }).length, 0);
});
