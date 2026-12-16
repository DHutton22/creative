export function installSaveNavigationGuard(
  win: Window,
  doc: Document,
  marker: string,
  isBlocked: () => boolean,
  onBlocked: () => void,
): () => void {
  const warn = (event: BeforeUnloadEvent) => {
    if (isBlocked()) event.preventDefault();
  };
  const blockLink = (event: MouseEvent) => {
    if (!isBlocked()) return;
    const target = event.target as Element | null;
    if (!target || typeof target.closest !== "function") return;
    const link = target.closest("a[href]") as HTMLAnchorElement | null;
    const signOut = target.closest('[aria-label="Sign out"]');
    if (!link && !signOut) return;
    if (link) {
      const url = new URL(link.href, win.location.href);
      if (link.target === "_blank" || event.ctrlKey || event.metaKey || event.shiftKey ||
          (url.pathname === win.location.pathname && url.search === win.location.search && url.hash)) return;
    }
    event.preventDefault();
    event.stopPropagation();
    onBlocked();
  };
  const pageUrl = win.location.href;
  const markerState = { ...win.history.state, stage2SaveGuard: marker };
  if (win.history.state?.stage2SaveGuard !== marker) win.history.pushState(markerState, "", pageUrl);
  const blockBack = (event: PopStateEvent) => {
    if (isBlocked()) {
      event.stopImmediatePropagation();
      win.history.pushState(markerState, "", pageUrl);
      onBlocked();
    } else if (win.location.href === pageUrl && event.state?.stage2SaveGuard !== marker) {
      event.stopImmediatePropagation();
      win.history.back();
    }
  };
  win.addEventListener("beforeunload", warn);
  win.addEventListener("popstate", blockBack, true);
  doc.addEventListener("click", blockLink, true);
  return () => {
    win.removeEventListener("beforeunload", warn);
    win.removeEventListener("popstate", blockBack, true);
    doc.removeEventListener("click", blockLink, true);
  };
}
