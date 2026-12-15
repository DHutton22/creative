import assert from "node:assert/strict";
import test from "node:test";
import { hasAnswer, hasValidFailureComment, isFailed } from "./failure.ts";

test("comment-only and blank values do not count as answers", () => {
  assert.equal(hasAnswer(null), false);
  assert.equal(hasAnswer("  "), false);
  assert.equal(hasAnswer(false), true);
  assert.equal(hasAnswer(0), true);
});

test("failure semantics preserve existing yes/no and two-bound numeric behavior", () => {
  assert.equal(isFailed({ type: "yes_no" }, false), true);
  assert.equal(isFailed({ type: "yes_no" }, true), false);
  assert.equal(isFailed({ type: "numeric", minValue: 1, maxValue: 5 }, 6), true);
  assert.equal(isFailed({ type: "numeric", min_value: 1, max_value: 5 }, 1), false);
  assert.equal(isFailed({ type: "numeric", minValue: 1 }, 0), false);
  assert.equal(isFailed({ type: "text" }, "problem"), false);
});

test("failure comments require three non-whitespace characters", () => {
  assert.equal(hasValidFailureComment("  \n "), false);
  assert.equal(hasValidFailureComment("a b "), false);
  assert.equal(hasValidFailureComment("a b c"), true);
});
