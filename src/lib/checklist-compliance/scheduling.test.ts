import { strict as assert } from "node:assert";
import { test } from "node:test";
import {
  calculateNextDueDate,
  calculateScheduledDueDate,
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
test("Fixed monthly schedules do not drift", () => {
  assert.equal(
    calculateScheduledDueDate(
      "monthly", "fixed_schedule", "2027-01-31", 1
    ),
    "2027-01-31"
  );

  assert.equal(
    calculateScheduledDueDate(
      "monthly", "fixed_schedule", "2027-01-31", 2
    ),
    "2027-02-28"
  );

  assert.equal(
    calculateScheduledDueDate(
      "monthly", "fixed_schedule", "2027-01-31", 3
    ),
    "2027-03-31"
  );
});

test("Previous completion determines the next due date", () => {
  assert.equal(
    calculateScheduledDueDate(
      "monthly",
      "previous_completion",
      "2026-12-01",
      2,
      "2026-12-05"
    ),
    "2027-01-05"
  );
});

test("Incomplete checks cannot generate the next due date", () => {
  assert.throws(
    () => calculateScheduledDueDate(
      "monthly",
      "previous_completion",
      "2026-12-01",
      2
    ),
    /Previous check must be completed/
  );
});

test("Fixed quarterly schedules retain their original anchor", () => {
  assert.equal(
    calculateScheduledDueDate(
      "quarterly", "fixed_schedule", "2027-01-31", 2
    ),
    "2027-04-30"
  );

  assert.equal(
    calculateScheduledDueDate(
      "quarterly", "fixed_schedule", "2027-01-31", 3
    ),
    "2027-07-31"
  );
});

test("Rejects invalid occurrence numbers", () => {
  assert.throws(
    () => calculateScheduledDueDate(
      "monthly", "fixed_schedule", "2027-01-31", 0
    ),
    /Occurrence number must be at least 1/
  );
});
