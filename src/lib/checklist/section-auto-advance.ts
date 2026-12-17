import { hasAnswer, hasValidFailureComment, isFailed, type AnswerValue, type FailureItem } from "./failure.ts";

type SectionItem = FailureItem & { id: string; photoRequired?: boolean };
type Answer = { value: AnswerValue; photo_url: string | null; comment: string | null };

export function sectionReady(
  items: SectionItem[],
  answers: ReadonlyMap<string, Answer>,
  failureCommentsEnabled: boolean,
): boolean {
  return items.some((item) => item.required || item.photoRequired) && items.every((item) => {
    const answer = answers.get(item.id);
    return (!item.required || hasAnswer(answer?.value)) &&
      (!item.photoRequired || !!answer?.photo_url) &&
      (!failureCommentsEnabled || !isFailed(item, answer?.value) || hasValidFailureComment(answer?.comment));
  });
}

interface SectionState {
  id: string;
  ready: boolean;
  blocked: boolean;
  isLast: boolean;
}

export class SectionAutoAdvance {
  private completed = new Set<string>();
  private visit: { id: string; eligible: boolean } | null = null;
  private timer: ReturnType<typeof setTimeout> | null = null;

  update(state: SectionState, canAdvance: () => boolean, advance: () => void): void {
    this.cancel();
    if (this.visit?.id !== state.id) {
      this.visit = { id: state.id, eligible: !state.ready && !this.completed.has(state.id) };
    }
    if (state.ready && !state.blocked) this.completed.add(state.id);
    if (!this.visit.eligible || !state.ready || state.blocked || state.isLast) return;
    this.timer = setTimeout(() => {
      this.timer = null;
      if (!canAdvance()) return;
      if (this.visit?.id !== state.id || !this.visit.eligible) return;
      this.visit.eligible = false;
      advance();
    }, 700);
  }

  cancel(): void {
    if (this.timer !== null) clearTimeout(this.timer);
    this.timer = null;
  }
}
