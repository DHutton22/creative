import assert from "node:assert/strict";
import test from "node:test";
import { fitImageWithinBounds } from "./photo-processing.ts";

test("photo dimensions scale down without changing the aspect ratio", () => {
  assert.deepEqual(fitImageWithinBounds(4000, 2000), { width: 1920, height: 960 });
});

test("photo dimensions are not enlarged when already within bounds", () => {
  assert.deepEqual(fitImageWithinBounds(800, 600), { width: 800, height: 600 });
});

test("invalid image dimensions are rejected", () => {
  assert.throws(() => fitImageWithinBounds(0, 600), /positive numbers/);
});
