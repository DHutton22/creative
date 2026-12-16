export interface OrderedAnswer {
  id?: string;
  run_id: string;
  item_id: string;
  value: boolean | string | number | null;
  comment: string | null;
  photo_url: string | null;
  stage2_revision: string | null;
  stage2_write_id: string | null;
}

export type AnswerPatch = Partial<Pick<OrderedAnswer, "value" | "comment" | "photo_url">>;
export type SaveStatus = "saving" | "saved" | "error";

export interface AnswerTransport {
  write(answer: OrderedAnswer, sectionId: string, writeId: string): Promise<OrderedAnswer>;
  read(runId: string, itemId: string): Promise<OrderedAnswer | null>;
}

export function canCompleteWithSaves(
  ready: boolean,
  locked: boolean,
  pendingDrafts: number,
  invalidDrafts: number,
  saves: Pick<OrderedAnswerSaves, "isBlocked"> | null,
): boolean {
  return ready && !locked && pendingDrafts === 0 && invalidDrafts === 0 && !!saves && !saves.isBlocked();
}

interface Entry {
  answer: OrderedAnswer;
  sectionId: string;
  generation: number;
  running: boolean;
  failed: { expected: string | null; writeId: string } | null;
  attemptedWrites: Set<string>;
  status: SaveStatus;
  timer?: ReturnType<typeof setTimeout>;
}

export class OrderedAnswerSaves {
  private entries = new Map<string, Entry>();
  private runId: string;
  private transport: AnswerTransport;
  private notify: (itemId: string, answer: OrderedAnswer, status: SaveStatus, error?: string) => void;
  private makeId: () => string;

  constructor(
    runId: string,
    answers: OrderedAnswer[],
    transport: AnswerTransport,
    notify: (itemId: string, answer: OrderedAnswer, status: SaveStatus, error?: string) => void,
    makeId: () => string = () => crypto.randomUUID(),
  ) {
    this.runId = runId;
    this.transport = transport;
    this.notify = notify;
    this.makeId = makeId;
    for (const answer of answers) {
      if (!answer.stage2_revision) throw new Error("Ordered answer migration is not installed");
      this.entries.set(answer.item_id, {
        answer, sectionId: "", generation: 0, running: false, failed: null,
        attemptedWrites: new Set(), status: "saved",
      });
    }
  }

  change(sectionId: string, itemId: string, patch: AnswerPatch, debounceMs = 0): void {
    const entry = this.entries.get(itemId) ?? {
      answer: {
        run_id: this.runId, item_id: itemId, value: null, comment: null, photo_url: null,
        stage2_revision: null, stage2_write_id: null,
      },
      sectionId, generation: 0, running: false, failed: null,
      attemptedWrites: new Set<string>(), status: "saved" as SaveStatus,
    };
    entry.answer = { ...entry.answer, ...patch };
    entry.sectionId = sectionId;
    entry.generation++;
    this.entries.set(itemId, entry);
    if (entry.timer) clearTimeout(entry.timer);
    entry.timer = undefined;
    if (entry.failed) {
      this.publish(itemId, entry, "error", "Save failed. Retry before leaving or completing.");
    } else {
      this.publish(itemId, entry, "saving");
      if (debounceMs > 0) {
        entry.timer = setTimeout(() => this.flush(itemId), debounceMs);
      } else if (!entry.running) {
        void this.save(itemId, entry);
      }
    }
  }

  flush(itemId: string): void {
    const entry = this.entries.get(itemId);
    if (!entry?.timer) return;
    clearTimeout(entry.timer);
    entry.timer = undefined;
    if (!entry.running && !entry.failed) void this.save(itemId, entry);
  }

  dispose(): void {
    for (const entry of this.entries.values()) {
      if (entry.timer) clearTimeout(entry.timer);
    }
  }

  isBlocked(): boolean {
    return [...this.entries.values()].some((entry) => entry.status !== "saved");
  }

  async retry(itemId: string): Promise<void> {
    const entry = this.entries.get(itemId);
    if (!entry?.failed || entry.running) return;
    entry.running = true;
    this.publish(itemId, entry, "saving");
    try {
      const current = await this.transport.read(this.runId, itemId);
      if ((current?.stage2_revision ?? null) !== entry.failed.expected &&
          (!current?.stage2_write_id || !entry.attemptedWrites.has(current.stage2_write_id))) {
        throw new Error("This answer changed elsewhere. Reload the checklist and review it before saving.");
      }
      entry.answer = {
        ...entry.answer,
        stage2_revision: current?.stage2_revision ?? null,
        stage2_write_id: current?.stage2_write_id ?? null,
      };
      entry.failed = null;
      entry.running = false;
      await this.save(itemId, entry);
    } catch (error) {
      entry.running = false;
      this.publish(itemId, entry, "error", error instanceof Error ? error.message : "Retry failed.");
    }
  }

  private async save(itemId: string, entry: Entry): Promise<void> {
    entry.running = true;
    const generation = entry.generation;
    const snapshot = { ...entry.answer };
    const writeId = this.makeId();
    entry.attemptedWrites.add(writeId);
    try {
      const saved = await this.transport.write(snapshot, entry.sectionId, writeId);
      if (!saved.stage2_revision || saved.stage2_write_id !== writeId) {
        throw new Error("Server did not confirm the saved answer.");
      }
      entry.answer = {
        ...entry.answer, stage2_revision: saved.stage2_revision, stage2_write_id: saved.stage2_write_id,
      };
      entry.attemptedWrites.clear();
      entry.running = false;
      if (entry.generation !== generation) {
        this.publish(itemId, entry, "saving");
        if (!entry.timer) void this.save(itemId, entry);
      } else {
        this.publish(itemId, entry, "saved");
      }
    } catch (error) {
      entry.running = false;
      if (entry.timer) clearTimeout(entry.timer);
      entry.timer = undefined;
      entry.failed = { expected: snapshot.stage2_revision, writeId };
      this.publish(itemId, entry, "error", error instanceof Error ? error.message : "Save failed.");
    }
  }

  private publish(itemId: string, entry: Entry, status: SaveStatus, error?: string): void {
    entry.status = status;
    this.notify(itemId, { ...entry.answer }, status, error);
  }
}
