import assert from "node:assert/strict";
import test from "node:test";
import { PhotoSession } from "./photo-session.ts";

test("a cancelled older upload cannot replace a newer photo", () => {
  const session = new PhotoSession();
  const oldUpload = session.begin();
  session.cancel();
  const newUpload = session.begin();
  let photo = "original";
  if (session.isCurrent(newUpload)) photo = "new";
  session.cancel();
  if (session.isCurrent(oldUpload)) photo = "old";
  assert.equal(photo, "new");
});
