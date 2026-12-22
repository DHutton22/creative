import assert from "node:assert/strict";
import test from "node:test";
import { compatibleMachines, isMaintenanceCentre } from "./start.ts";

const machines = [
  { id: "one", work_centre_id: "north" },
  { id: "two", work_centre_id: "south" },
  { id: "three", work_centre_id: "north" },
  { id: "unassigned", work_centre_id: null },
];

test("only the Maintenance work centre uses folder-first navigation", () => {
  assert.equal(isMaintenanceCentre(" Maintenance "), true);
  assert.equal(isMaintenanceCentre("Maintenance Bay"), false);
  assert.equal(isMaintenanceCentre("Production"), false);
  assert.equal(isMaintenanceCentre(null), false);
});

test("machine and work centre constraints both apply when selecting a machine", () => {
  assert.deepEqual(compatibleMachines({ machine_id: null, work_centre_id: null }, machines), machines);
  assert.deepEqual(compatibleMachines({ machine_id: null, work_centre_id: "north" }, machines).map(m => m.id), ["one", "three"]);
  assert.deepEqual(compatibleMachines({ machine_id: "two", work_centre_id: null }, machines).map(m => m.id), ["two"]);
  assert.deepEqual(compatibleMachines({ machine_id: "two", work_centre_id: "north" }, machines), []);
  assert.deepEqual(compatibleMachines({ machine_id: "missing", work_centre_id: null }, machines), []);
});
