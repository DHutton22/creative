type Timer = ReturnType<typeof setTimeout>;
type Draft = { pending: boolean; committed?: string; timer?: Timer };

export class DraftAutosave {
  private drafts = new Map<string, Draft>();
  private schedule: typeof setTimeout;
  private cancel: typeof clearTimeout;

  constructor(schedule: typeof setTimeout = setTimeout, cancel: typeof clearTimeout = clearTimeout) {
    this.schedule = schedule;
    this.cancel = cancel;
  }

  edit(itemId: string, value: string, commit: (value: string) => boolean): void {
    const draft = this.drafts.get(itemId) ?? { pending: false };
    if (draft.timer) this.cancel(draft.timer);
    draft.pending = true;
    draft.timer = this.schedule(() => this.flush(itemId, value, commit), 900);
    this.drafts.set(itemId, draft);
  }

  flush(itemId: string, value: string, commit: (value: string) => boolean): void {
    const draft = this.drafts.get(itemId) ?? { pending: false };
    if (draft.timer) this.cancel(draft.timer);
    draft.timer = undefined;
    if (!draft.pending && draft.committed === value) return;
    draft.pending = false;
    if (commit(value)) draft.committed = value;
    this.drafts.set(itemId, draft);
  }

  dispose(): void {
    for (const draft of this.drafts.values()) {
      if (draft.timer) this.cancel(draft.timer);
    }
    this.drafts.clear();
  }
}
