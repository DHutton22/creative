import assert from "node:assert/strict";
import test from "node:test";
import { isTypingElement, shouldAutoAdvance, type SectionAdvanceInput } from "./section-advance.ts";

const ready: SectionAdvanceInput = {
  isLastSection: false,
  sectionComplete: true,
  seenIncomplete: true,
  sectionHasFailedItem: false,
  missingPhotos: 0,
  hasPendingInput: false,
  isTyping: false,
  isSaving: false,
  hasSaveErrors: false,
  isCompleting: false,
};

test("advances when a section has just been finished and nothing needs attention", () => {
  assert.equal(shouldAutoAdvance(ready), true);
});

test("never advances from the last section", () => {
  assert.equal(shouldAutoAdvance({ ...ready, isLastSection: true }), false);
});

test("does not advance a section that is not complete", () => {
  assert.equal(shouldAutoAdvance({ ...ready, sectionComplete: false }), false);
});

test("does not jump away from a section that was already complete when it was opened", () => {
  assert.equal(shouldAutoAdvance({ ...ready, seenIncomplete: false }), false);
});

test("stays put when an item failed so the operator can add a comment or photo", () => {
  assert.equal(shouldAutoAdvance({ ...ready, sectionHasFailedItem: true }), false);
});

test("stays put while a required photo is missing", () => {
  assert.equal(shouldAutoAdvance({ ...ready, missingPhotos: 1 }), false);
});

test("never interrupts typing or uncommitted input", () => {
  assert.equal(shouldAutoAdvance({ ...ready, isTyping: true }), false);
  assert.equal(shouldAutoAdvance({ ...ready, hasPendingInput: true }), false);
});

test("waits for saves and never advances over a save error or while completing", () => {
  assert.equal(shouldAutoAdvance({ ...ready, isSaving: true }), false);
  assert.equal(shouldAutoAdvance({ ...ready, hasSaveErrors: true }), false);
  assert.equal(shouldAutoAdvance({ ...ready, isCompleting: true }), false);
});

test("recognises text, number, comment and select fields as typing", () => {
  assert.equal(isTypingElement({ tagName: "INPUT" }), true);
  assert.equal(isTypingElement({ tagName: "textarea" }), true);
  assert.equal(isTypingElement({ tagName: "SELECT" }), true);
  assert.equal(isTypingElement({ tagName: "DIV", isContentEditable: true }), true);
  assert.equal(isTypingElement({ tagName: "BUTTON" }), false);
  assert.equal(isTypingElement(null), false);
});
