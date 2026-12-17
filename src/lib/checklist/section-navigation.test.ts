import assert from "node:assert/strict";
import test from "node:test";
import { revealChecklistTarget } from "./section-navigation.ts";

test("section navigation reveals and focuses the question without smooth scrolling", () => {
  const calls: unknown[] = [];
  const target = {
    style: { scrollMarginTop: "" },
    scrollIntoView: (options?: boolean | ScrollIntoViewOptions) => { calls.push(options); },
    focus: (options?: FocusOptions) => { calls.push(options); },
  };
  revealChecklistTarget(target, null);
  assert.equal(target.style.scrollMarginTop, "16px");
  assert.deepEqual(calls, [
    { block: "start", inline: "nearest", behavior: "instant" },
    { preventScroll: true },
  ]);
});

test("section navigation reserves space for fixed and sticky headers, including before they stick", () => {
  const oldGetComputedStyle = globalThis.getComputedStyle;
  let position = "fixed";
  globalThis.getComputedStyle = () => ({ position, top: "10px" }) as CSSStyleDeclaration;
  try {
    const target = { style: { scrollMarginTop: "" }, scrollIntoView() {}, focus() {} };
    let top = 10;
    const header = { getBoundingClientRect: () => ({ top, bottom: top + 64, height: 64 }) } as HTMLElement;
    revealChecklistTarget(target, header);
    assert.equal(target.style.scrollMarginTop, "90px");
    position = "sticky";
    revealChecklistTarget(target, header);
    assert.equal(target.style.scrollMarginTop, "90px");
    top = 100;
    revealChecklistTarget(target, header);
    assert.equal(target.style.scrollMarginTop, "90px");
    position = "static";
    revealChecklistTarget(target, header);
    assert.equal(target.style.scrollMarginTop, "16px");
  } finally {
    globalThis.getComputedStyle = oldGetComputedStyle;
  }
});
