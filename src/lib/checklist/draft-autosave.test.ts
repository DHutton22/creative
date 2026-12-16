import assert from "node:assert/strict";
import test from "node:test";
import { DraftAutosave } from "./draft-autosave.ts";

test("autosave and blur commit a draft only once, regardless of which fires first", async () => {
  const drafts = new DraftAutosave();
  const committed: string[] = [];
  const commit = (value: string) => { committed.push(value); return true; };
  drafts.edit("q", "first", commit);
  drafts.flush("q", "first", commit);
  await new Promise((resolve) => setTimeout(resolve, 950));
  assert.deepEqual(committed, ["first"]);
  drafts.edit("q", "intermediate", commit);
  drafts.edit("q", "latest", commit);
  await new Promise((resolve) => setTimeout(resolve, 950));
  drafts.flush("q", "latest", commit);
  assert.deepEqual(committed, ["first", "latest"]);
  drafts.dispose();
});

test("an invalid draft can be retried instead of being marked committed", () => {
  const drafts = new DraftAutosave();
  let attempts = 0;
  const commit = () => { attempts++; return false; };
  drafts.edit("q", "invalid", commit);
  drafts.flush("q", "invalid", commit);
  drafts.flush("q", "invalid", commit);
  assert.equal(attempts, 2);
  drafts.dispose();
});
