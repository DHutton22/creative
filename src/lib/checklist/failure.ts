export const MIN_FAILURE_COMMENT_CHARACTERS = 3;

export interface FailureItem {
  type: "yes_no" | "numeric" | "text";
  required?: boolean;
  minValue?: number;
  maxValue?: number;
  min_value?: number;
  max_value?: number;
}

export type AnswerValue = boolean | number | string | null;

export function hasAnswer(value: AnswerValue | undefined): boolean {
  return value !== null && value !== undefined &&
    (typeof value !== "string" || value.trim().length > 0);
}

export function isFailed(item: FailureItem, value: AnswerValue | undefined): boolean {
  if (!hasAnswer(value)) return false;
  if (item.type === "yes_no") return value === false;
  if (item.type !== "numeric") return false;
  const min = item.minValue ?? item.min_value;
  const max = item.maxValue ?? item.max_value;
  const numeric = Number(value);
  return Number.isFinite(numeric) &&
    ((min !== undefined && numeric < min) || (max !== undefined && numeric > max));
}

export function hasValidFailureComment(comment: string | null | undefined): boolean {
  return typeof comment === "string" &&
    Array.from(comment).filter((character) => !/\s/u.test(character)).length >=
      MIN_FAILURE_COMMENT_CHARACTERS;
}

export function isFailureCommentRequired(
  item: FailureItem,
  value: AnswerValue | undefined,
  comment: string | null | undefined
): boolean {
  return isFailed(item, value) && !hasValidFailureComment(comment);
}
