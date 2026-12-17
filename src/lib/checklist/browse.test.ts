import assert from "node:assert/strict";
import test from "node:test";
import { availableWorkCentre, maintenanceTaskPriority, matchesCompletionDate, matchesSearch } from "./browse.ts";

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
