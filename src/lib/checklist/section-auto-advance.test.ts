import assert from "node:assert/strict";
import test from "node:test";
import { SectionAutoAdvance, sectionReady } from "./section-auto-advance.ts";

const items = [
  { id: "required", type: "yes_no" as const, required: true },
  { id: "optional", type: "text" as const },
  { id: "photo", type: "text" as const, photoRequired: true },
];
const answer = (value: boolean | string | null, photo_url: string | null = null, comment: string | null = null) =>
  ({ value, photo_url, comment });
const ready = { id: "one", ready: true, blocked: false, isLast: false };

test("required answers and photos gate readiness, optional answers do not", () => {
  const answers = new Map([
    ["required", answer(true)],
    ["photo", answer(null, "photo")],
  ]);
  assert.equal(sectionReady(items, answers, false), true);
  answers.delete("required");
  assert.equal(sectionReady(items, answers, false), false);
  answers.set("required", answer(true));
  answers.set("photo", answer(null));
  assert.equal(sectionReady(items, answers, false), false);
  assert.equal(sectionReady([{ id: "optional", type: "text" }], new Map(), false), false);
});

test("failure-comment validation follows the existing feature setting", () => {
  const answers = new Map([["required", answer(false)], ["photo", answer(null, "photo")]]);
  assert.equal(sectionReady(items, answers, true), false);
  assert.equal(sectionReady(items, answers, false), true);
  answers.set("required", answer(false, null, "Needs repair"));
  assert.equal(sectionReady(items, answers, true), true);
});

test("advances 700ms after a previously incomplete section is saved", (t) => {
  t.mock.timers.enable({ apis: ["setTimeout"] });
  const controller = new SectionAutoAdvance();
  let advances = 0;
  const advance = () => { advances++; };
  controller.update({ ...ready, ready: false }, () => true, advance);
  controller.update({ ...ready, blocked: true }, () => true, advance);
  t.mock.timers.tick(1000);
  assert.equal(advances, 0);
  controller.update(ready, () => true, advance);
  t.mock.timers.tick(699);
  assert.equal(advances, 0);
  t.mock.timers.tick(1);
  assert.equal(advances, 1);
});

test("failed or pending saves, incomplete sections and the last section do not advance", (t) => {
  t.mock.timers.enable({ apis: ["setTimeout"] });
  const controller = new SectionAutoAdvance();
  let advances = 0;
  const advance = () => { advances++; };
  controller.update({ ...ready, ready: false }, () => true, advance);
  controller.update({ ...ready, blocked: true }, () => true, advance);
  t.mock.timers.tick(1000);
  controller.update({ ...ready, isLast: true }, () => true, advance);
  t.mock.timers.tick(1000);
  controller.update(ready, () => false, advance);
  t.mock.timers.tick(1000);
  assert.equal(advances, 0);
  controller.update(ready, () => true, advance);
  controller.update({ ...ready, ready: false }, () => true, advance);
  t.mock.timers.tick(1000);
  assert.equal(advances, 0);
});

test("revisiting or editing a completed section never advances it again", (t) => {
  t.mock.timers.enable({ apis: ["setTimeout"] });
  const controller = new SectionAutoAdvance();
  let advances = 0;
  const advance = () => { advances++; };
  controller.update({ ...ready, ready: false }, () => true, advance);
  controller.update(ready, () => true, advance);
  controller.cancel();
  controller.update({ ...ready, id: "two", ready: false }, () => true, advance);
  controller.update(ready, () => true, advance);
  controller.update({ ...ready, ready: false }, () => true, advance);
  controller.update(ready, () => true, advance);
  t.mock.timers.tick(1000);
  assert.equal(advances, 0);

  const alreadyComplete = new SectionAutoAdvance();
  alreadyComplete.update(ready, () => true, advance);
  alreadyComplete.update({ ...ready, ready: false }, () => true, advance);
  alreadyComplete.update(ready, () => true, advance);
  t.mock.timers.tick(1000);
  assert.equal(advances, 0);
});
