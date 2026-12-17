/**
 * Rules for jumping an operator on to the next checklist section.
 *
 * The jump only happens when the operator has just finished a section by tapping
 * an answer. It never fires while they are typing, while anything is still
 * saving, or when the section needs their attention (a failed item, a missing
 * photo). Operators can always move on with the "Next Section" button.
 */

export interface SectionAdvanceInput {
  /** The operator is on the last section, so there is nothing to jump to. */
  isLastSection: boolean;
  /** Every item in the section now has an answer. */
  sectionComplete: boolean;
  /** The section was seen incomplete during this session (so we did not just load a finished one). */
  seenIncomplete: boolean;
  /** At least one item in the section is failed (yes/no false, or out of range). */
  sectionHasFailedItem: boolean;
  /** Required photos still missing in this section. */
  missingPhotos: number;
  /** Text or number fields have draft values that are not committed yet. */
  hasPendingInput: boolean;
  /** Keyboard focus is in a text, number or comment field. */
  isTyping: boolean;
  /** An answer or photo is still saving. */
  isSaving: boolean;
  /** An answer failed to save and needs a retry. */
  hasSaveErrors: boolean;
  /** The checklist is being completed or aborted. */
  isCompleting: boolean;
}

export function shouldAutoAdvance(input: SectionAdvanceInput): boolean {
  return (
    !input.isLastSection &&
    input.sectionComplete &&
    input.seenIncomplete &&
    !input.sectionHasFailedItem &&
    input.missingPhotos === 0 &&
    !input.hasPendingInput &&
    !input.isTyping &&
    !input.isSaving &&
    !input.hasSaveErrors &&
    !input.isCompleting
  );
}

/** True when the focused element is somewhere the operator types. */
export function isTypingElement(element: { tagName?: string; isContentEditable?: boolean } | null | undefined): boolean {
  if (!element) return false;
  const tag = (element.tagName ?? "").toUpperCase();
  return tag === "INPUT" || tag === "TEXTAREA" || tag === "SELECT" || element.isContentEditable === true;
}
