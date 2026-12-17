export function revealChecklistTarget(
  target: Pick<HTMLElement, "scrollIntoView" | "focus"> & { style: Pick<CSSStyleDeclaration, "scrollMarginTop"> },
  header: HTMLElement | null,
) {
  const headerStyle = header && getComputedStyle(header);
  const rect = header?.getBoundingClientRect();
  const stickyTop = Number.parseFloat(headerStyle?.top ?? "") || 0;
  const offset = !rect ? 0 : headerStyle?.position === "sticky" ? Math.max(0, stickyTop + rect.height) :
    headerStyle?.position === "fixed" ? Math.max(0, rect.bottom) : 0;
  target.style.scrollMarginTop = `${offset + 16}px`;
  target.scrollIntoView({ block: "start", inline: "nearest", behavior: "instant" });
  target.focus({ preventScroll: true });
}
