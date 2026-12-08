import { strict as assert } from "node:assert";
import { test } from "node:test";
import {
  calculateNextDueDate,
  isOperatingDay
} from "./scheduling";

test("Daily checklist", () => {
  assert.equal(
    calculateNextDueDate("daily", "2026-12-08"),
    "2026-12-09"
  );
});

test("Weekly checklist", () => {
  assert.equal(
    calculateNextDueDate("weekly", "2026-12-08"),
    "2026-12-15"
  );
});

test("Monthly checklist at month end", () => {
  assert.equal(
    calculateNextDueDate("monthly", "2027-01-31"),
    "2027-02-28"
  );
});

test("Quarterly checklist", () => {
  assert.equal(
    calculateNextDueDate("quarterly", "2027-01-31"),
    "2027-04-30"
  );
});

test("Biannual checklist", () => {
  assert.equal(
    calculateNextDueDate("biannual", "2026-12-08"),
    "2027-06-08"
  );
});

test("Annual checklist", () => {
  assert.equal(
    calculateNextDueDate("annual", "2026-12-08"),
    "2027-12-08"
  );
});

test("Every-shift requires shift configuration", () => {
  assert.throws(() =>
    calculateNextDueDate("every_shift", "2026-12-08")
  );
});

test("Monday to Friday operating days", () => {
  assert.equal(isOperatingDay("2026-12-08"), true);
  assert.equal(isOperatingDay("2026-12-12"), false);
});
