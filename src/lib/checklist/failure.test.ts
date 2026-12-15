import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import {
  hasAnswer,
  hasValidFailureComment,
  isFailed,
  isFailureCommentRequired,
} from "./failure.ts";

interface FailureCase {
  name: string;
  item: {
    type: "yes_no" | "numeric" | "text";
    required?: boolean;
    minValue?: number;
    maxValue?: number;
    min_value?: number;
    max_value?: number;
  };
  value: boolean | number | string | null;
  comment: string | null;
  expectedFailed: boolean;
  expectedCommentRequired: boolean;
}

const cases = JSON.parse(
  readFileSync(new URL("../../../supabase/tests/failure-parity-cases.json", import.meta.url), "utf8")
) as FailureCase[];

test("shared TypeScript and SQL failure cases match client semantics", () => {
  for (const testCase of cases) {
    assert.equal(isFailed(testCase.item, testCase.value), testCase.expectedFailed, testCase.name);
    assert.equal(
      isFailureCommentRequired(testCase.item, testCase.value, testCase.comment),
      testCase.expectedCommentRequired,
      testCase.name
    );
  }
});

test("comment-only and blank values do not count as answers", () => {
  assert.equal(hasAnswer(null), false);
  assert.equal(hasAnswer("  "), false);
  assert.equal(hasAnswer(false), true);
  assert.equal(hasAnswer(0), true);
});

test("failure comments require three non-whitespace characters", () => {
  assert.equal(hasValidFailureComment("  \n "), false);
  assert.equal(hasValidFailureComment("a b "), false);
  assert.equal(hasValidFailureComment("a b c"), true);
});
