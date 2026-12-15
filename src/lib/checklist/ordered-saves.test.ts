import assert from "node:assert/strict";
import test from "node:test";
import { canCompleteWithSaves, OrderedAnswerSaves, type OrderedAnswer, type AnswerTransport, type SaveStatus } from "./ordered-saves.ts";

type Job = {
  answer: OrderedAnswer;
  writeId: string;
  resolve: (value: OrderedAnswer) => void;
  reject: (error: Error) => void;
};

function harness(initial?: OrderedAnswer) {
  let stored: OrderedAnswer | null = initial ? { ...initial } : null;
  let revision = 0;
  let sequence = 0;
  const jobs: Job[] = [];
  const notifications: { answer: OrderedAnswer; status: SaveStatus; error?: string }[] = [];
  const transport: AnswerTransport = {
    write(answer, _section, writeId) {
      return new Promise((resolve, reject) => jobs.push({ answer: { ...answer }, writeId, resolve, reject }));
    },
    async read() { return stored ? { ...stored } : null; },
  };
  const saves = new OrderedAnswerSaves("run", initial ? [initial] : [], transport,
    (_item, answer, status, error) => notifications.push({ answer, status, error }),
    () => `write-${++sequence}`);
  const commit = (job: Job) => {
    if ((stored?.stage2_revision ?? null) !== job.answer.stage2_revision) {
      throw new Error("revision conflict");
    }
    stored = { ...job.answer, stage2_revision: `revision-${++revision}`, stage2_write_id: job.writeId };
    return { ...stored };
  };
  const finish = async (job: Job) => {
    job.resolve(commit(job));
    await new Promise<void>((resolve) => setImmediate(resolve));
  };
  return {
    saves, jobs, notifications, commit, finish,
    stored: () => stored,
    replaceStored: (answer: OrderedAnswer) => { stored = answer; },
  };
}

test("rapid edits keep newer local input while serializing full answer snapshots", async () => {
  const h = harness();
  h.saves.change("s", "q", { value: true, comment: "original", photo_url: "photo" });
  h.saves.change("s", "q", { value: false });
  h.saves.change("s", "q", { value: 7 });
  h.saves.change("s", "q", { value: "latest", comment: "updated" });
  assert.equal(h.jobs.length, 1);
  assert.equal(h.saves.isBlocked(), true);
  await h.finish(h.jobs[0]);
  assert.equal(h.notifications.at(-1)?.answer.value, "latest");
  assert.equal(h.notifications.at(-1)?.status, "saving");
  assert.equal(h.jobs.length, 2);
  assert.equal(h.jobs[1].answer.photo_url, "photo");
  await h.finish(h.jobs[1]);
  assert.equal(h.stored()?.value, "latest");
  assert.equal(h.stored()?.comment, "updated");
  assert.equal(h.stored()?.photo_url, "photo");
  assert.equal(h.saves.isBlocked(), false);
});

test("comment drafts debounce and flush on blur without losing another answer field", async () => {
  const h = harness();
  h.saves.change("s", "q", { value: false, photo_url: "photo" });
  h.saves.change("s", "q", { comment: "a" }, 400);
  h.saves.change("s", "q", { comment: "abc" }, 400);
  await h.finish(h.jobs[0]);
  assert.equal(h.jobs.length, 1);
  assert.equal(h.saves.isBlocked(), true);
  h.saves.flush("q");
  assert.equal(h.jobs.length, 2);
  assert.equal(h.jobs[1].answer.comment, "abc");
  assert.equal(h.jobs[1].answer.photo_url, "photo");
  await h.finish(h.jobs[1]);
  assert.equal(h.stored()?.comment, "abc");
  assert.equal(h.saves.isBlocked(), false);
});

test("independent answers tolerate server responses arriving out of order", async () => {
  const values = new Map<string, OrderedAnswer>();
  const jobs: Job[] = [];
  let seq = 0;
  const saves = new OrderedAnswerSaves("run", [], {
    write(answer, _section, writeId) {
      return new Promise((resolve, reject) => jobs.push({ answer, writeId, resolve, reject }));
    },
    async read(_run, item) { return values.get(item) ?? null; },
  }, () => {}, () => `write-${++seq}`);
  saves.change("s", "one", { value: 1 });
  saves.change("s", "two", { value: 2 });
  for (const job of [...jobs].reverse()) {
    const saved = { ...job.answer, stage2_revision: `rev-${job.writeId}`, stage2_write_id: job.writeId };
    values.set(saved.item_id, saved);
    job.resolve(saved);
  }
  await new Promise<void>((resolve) => setImmediate(resolve));
  assert.equal(values.get("one")?.value, 1);
  assert.equal(values.get("two")?.value, 2);
  assert.equal(saves.isBlocked(), false);
});

test("failure blocks completion and navigation until an explicit retry persists the latest edit", async () => {
  const h = harness();
  h.saves.change("s", "q", { value: "first", comment: "keep", photo_url: "photo" });
  assert.equal(canCompleteWithSaves(true, false, 0, 0, h.saves), false);
  h.jobs[0].reject(new Error("network timeout"));
  await new Promise<void>((resolve) => setImmediate(resolve));
  h.saves.change("s", "q", { value: "newest" });
  assert.equal(h.jobs.length, 1);
  assert.equal(h.saves.isBlocked(), true);
  assert.equal(canCompleteWithSaves(true, false, 0, 0, h.saves), false);
  assert.equal(h.notifications.at(-1)?.status, "error");
  const retry = h.saves.retry("q");
  await new Promise<void>((resolve) => setImmediate(resolve));
  await h.finish(h.jobs[1]);
  await retry;
  assert.equal(h.stored()?.value, "newest");
  assert.equal(h.stored()?.comment, "keep");
  assert.equal(h.stored()?.photo_url, "photo");
  assert.equal(h.saves.isBlocked(), false);
  assert.equal(canCompleteWithSaves(true, false, 0, 0, h.saves), true);
  assert.equal(canCompleteWithSaves(true, false, 1, 0, h.saves), false);
  assert.equal(canCompleteWithSaves(true, false, 0, 1, h.saves), false);
  assert.throws(() => h.commit(h.jobs[0]), /revision conflict/);
});

test("retry recovers if a timed-out request commits after the retry reads", async () => {
  const h = harness();
  h.saves.change("s", "q", { value: "old" });
  h.jobs[0].reject(new Error("timeout"));
  await new Promise<void>((resolve) => setImmediate(resolve));
  h.saves.change("s", "q", { value: "new" });
  const firstRetry = h.saves.retry("q");
  await new Promise<void>((resolve) => setImmediate(resolve));
  h.commit(h.jobs[0]);
  assert.throws(() => h.commit(h.jobs[1]), /revision conflict/);
  h.jobs[1].reject(new Error("revision conflict"));
  await firstRetry;
  assert.equal(h.saves.isBlocked(), true);
  const secondRetry = h.saves.retry("q");
  await new Promise<void>((resolve) => setImmediate(resolve));
  await h.finish(h.jobs[2]);
  await secondRetry;
  assert.equal(h.stored()?.value, "new");
  assert.equal(h.saves.isBlocked(), false);
});

test("retry does not silently overwrite an answer changed by another writer", async () => {
  const h = harness();
  h.saves.change("s", "q", { value: true });
  h.jobs[0].reject(new Error("timeout"));
  await new Promise<void>((resolve) => setImmediate(resolve));
  h.replaceStored({ ...h.jobs[0].answer, value: false, stage2_revision: "other", stage2_write_id: "other" });
  await h.saves.retry("q");
  assert.equal(h.jobs.length, 1);
  assert.equal(h.stored()?.value, false);
  assert.match(h.notifications.at(-1)?.error ?? "", /changed elsewhere/);
  assert.equal(h.saves.isBlocked(), true);
});

test("refreshing after persistence retains the answer, comment and photograph", async () => {
  const h = harness();
  h.saves.change("s", "q", { value: 10, comment: "note", photo_url: "photo" });
  await h.finish(h.jobs[0]);
  const refreshed = h.stored();
  assert.ok(refreshed);
  const afterRefresh = harness(refreshed);
  afterRefresh.saves.change("s", "q", { value: 11 });
  await afterRefresh.finish(afterRefresh.jobs[0]);
  assert.equal(afterRefresh.stored()?.value, 11);
  assert.equal(afterRefresh.stored()?.comment, "note");
  assert.equal(afterRefresh.stored()?.photo_url, "photo");
});
