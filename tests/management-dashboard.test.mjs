import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import vm from "node:vm";
import ts from "typescript";
import { jsx, jsxs } from "react/jsx-runtime";
import { renderToStaticMarkup } from "react-dom/server";

function compile(path, imports) {
  const source = readFileSync(new URL(path, import.meta.url), "utf8");
  const compiled = ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, jsx: ts.JsxEmit.ReactJSX },
  }).outputText;
  const exports = {};
  vm.runInNewContext(compiled, {
    exports,
    console: { error() {} },
    require(name) {
      if (name === "react/jsx-runtime") return { jsx, jsxs };
      if (name in imports) return imports[name];
      throw new Error(`Unexpected import: ${name}`);
    },
  });
  return exports;
}

function dashboard(role, { authenticated = true, profileError = null } = {}) {
  let profileReads = 0;
  const client = {
    auth: { getUser: async () => ({ data: { user: authenticated ? { id: "manager" } : null }, error: null }) },
    from(table) {
      assert.equal(table, "users");
      profileReads++;
      return {
        select(column) {
          assert.equal(column, "role");
          return {
            eq(column, value) {
              assert.equal(column, "id");
              assert.equal(value, "manager");
              return { single: async () => ({ data: role ? { role } : null, error: profileError }) };
            },
          };
        },
      };
    },
  };
  const component = () => jsx("h1", { children: "Admin Dashboard" });
  const page = compile("../src/app/(dashboard)/admin/dashboard/page.tsx", {
    "@/lib/supabase/server": { createClient: async () => client },
    "@/components/ManagementDashboard": { ManagementDashboard: component },
    "next/navigation": { redirect: (url) => { throw new Error(`redirect:${url}`); } },
  }).default;
  return { page, component, profileReads: () => profileReads };
}

test("direct dashboard access requires authentication and retains the portal URL after login", async () => {
  const route = dashboard(null, { authenticated: false });
  await assert.rejects(route.page(), /redirect:\/login\?redirectTo=%2Fadmin%2Fdashboard/);
  assert.equal(route.profileReads(), 0);
});

test("only admins and supervisors can render the management dashboard", async () => {
  for (const role of ["admin", "supervisor"]) {
    const route = dashboard(role);
    assert.equal((await route.page()).type, route.component);
  }
  for (const role of ["operator", "maintenance", "quality", "manager", null]) {
    await assert.rejects(dashboard(role).page(), /redirect:\/work-centres/);
  }
  await assert.rejects(dashboard("admin", { profileError: new Error("unavailable") }).page(), /redirect:\/work-centres/);
});

test("the restored management view keeps the existing activity dashboard and action links", () => {
  const { ManagementDashboard } = compile("../src/components/ManagementDashboard.tsx", {
    "@/components/TrafficLightDashboard": {
      TrafficLightDashboard: () => jsx("div", { children: "Existing activity feed and checklist status" }),
    },
    "@/app/(dashboard)/admin/dashboard/compliance-live/page": {
      default: () => jsx("div", { children: "Scheduled compliance filters" }),
    },
    "next/link": { default: ({ children, ...props }) => jsx("a", { ...props, children }) },
  });
  const html = renderToStaticMarkup(jsx(ManagementDashboard, {}));
  assert.match(html, /Admin Dashboard/);
  assert.match(html, /Existing activity feed and checklist status/);
  assert.match(html, /Scheduled compliance filters/);
  assert.match(html, /href="\/checklists\/new"/);
  assert.match(html, /href="\/reports"/);
});
