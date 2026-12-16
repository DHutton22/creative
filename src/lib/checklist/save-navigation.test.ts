import assert from "node:assert/strict";
import test from "node:test";
import { installSaveNavigationGuard } from "./save-navigation.ts";

class FakeDocument extends EventTarget {
  link: { href: string; target: string } | null = null;
  signOut = false;
  closest(selector: string) {
    return selector === "a[href]" ? this.link : this.signOut ? this : null;
  }
}

test("pending saves block links, sign-out, unload and browser back; navigation resumes after saving", () => {
  let blocked = true;
  let warnings = 0;
  let backs = 0;
  const pushes: string[] = [];
  const location = new URL("https://example.test/checklists/run");
  const history = {
    state: {},
    pushState(state: object, _unused: string, url: string) {
      this.state = state;
      location.href = url;
      pushes.push(url);
    },
    back() { backs++; },
  };
  const win = Object.assign(new EventTarget(), { history, location });
  const doc = new FakeDocument();
  const dispose = installSaveNavigationGuard(
    win as unknown as Window, doc as unknown as Document, "marker", () => blocked, () => { warnings++; },
  );
  const unload = new Event("beforeunload", { cancelable: true });
  win.dispatchEvent(unload);
  assert.equal(unload.defaultPrevented, true);

  doc.link = { href: "https://example.test/checklists", target: "" };
  const click = new Event("click", { cancelable: true });
  doc.dispatchEvent(click);
  assert.equal(click.defaultPrevented, true);
  doc.link = null;
  doc.signOut = true;
  const signOut = new Event("click", { cancelable: true });
  doc.dispatchEvent(signOut);
  assert.equal(signOut.defaultPrevented, true);

  location.href = "https://example.test/previous";
  win.dispatchEvent(new Event("popstate"));
  assert.equal(location.href, "https://example.test/checklists/run");
  assert.equal(pushes.length, 2);
  assert.equal(warnings, 3);

  blocked = false;
  const allowed = new Event("click", { cancelable: true });
  doc.dispatchEvent(allowed);
  assert.equal(allowed.defaultPrevented, false);
  win.dispatchEvent(new Event("popstate"));
  assert.equal(backs, 1);
  dispose();
});
