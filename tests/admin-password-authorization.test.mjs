import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import vm from "node:vm";
import ts from "typescript";

const routePath = new URL("../src/app/api/admin/users/route.ts", import.meta.url);
const compiledRoute = ts.transpileModule(readFileSync(routePath, "utf8"), {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
}).outputText;

function createRoute({ user, role, profileError = null }) {
  let privilegedClients = 0;
  const passwordUpdates = [];
  const sessionClient = {
    auth: { getUser: async () => ({ data: { user }, error: null }) },
    from: () => ({
      select: () => ({
        eq: () => ({
          single: async () => ({
            data: role ? { role } : null,
            error: profileError,
          }),
        }),
      }),
    }),
  };
  const adminClient = {
    auth: {
      admin: {
        updateUserById: async (id, attributes) => {
          passwordUpdates.push({ id, attributes });
          return { error: null };
        },
      },
    },
  };
  const modules = {
    "@supabase/supabase-js": {
      createClient: () => {
        privilegedClients++;
        return adminClient;
      },
    },
    "next/server": { NextResponse: { json: (body, options) => Response.json(body, options) } },
    "@/lib/supabase/server": { createClient: async () => sessionClient },
  };
  const exports = {};
  vm.runInNewContext(compiledRoute, {
    exports,
    require: (name) => {
      if (!Object.hasOwn(modules, name)) throw new Error(`Unexpected import: ${name}`);
      return modules[name];
    },
    process: { env: { NEXT_PUBLIC_SUPABASE_URL: "https://example.test", SUPABASE_SERVICE_ROLE_KEY: "test-only" } },
    console,
  });
  return {
    patch: exports.PATCH,
    passwordUpdates,
    getPrivilegedClients: () => privilegedClients,
  };
}

const request = () => ({
  json: async () => ({ id: "another-user", password: "example-password" }),
});

test("unauthenticated requests cannot initialize a privileged client", async () => {
  const route = createRoute({ user: null });
  assert.equal((await route.patch(request())).status, 401);
  assert.equal(route.getPrivilegedClients(), 0);
});

test("operators and supervisors cannot reset another user's password", async () => {
  for (const role of ["operator", "supervisor"]) {
    const route = createRoute({ user: { id: "caller" }, role });
    assert.equal((await route.patch(request())).status, 403);
    assert.equal(route.getPrivilegedClients(), 0);
    assert.equal(route.passwordUpdates.length, 0);
  }
});

test("a failed profile lookup is forbidden", async () => {
  const route = createRoute({ user: { id: "caller" }, role: "admin", profileError: new Error("lookup failed") });
  assert.equal((await route.patch(request())).status, 403);
  assert.equal(route.getPrivilegedClients(), 0);
});

test("an authenticated administrator can reset a user's password", async () => {
  const route = createRoute({ user: { id: "admin" }, role: "admin" });
  assert.equal((await route.patch(request())).status, 200);
  assert.equal(route.getPrivilegedClients(), 1);
  assert.equal(route.passwordUpdates.length, 1);
  assert.equal(route.passwordUpdates[0].id, "another-user");
  assert.equal(route.passwordUpdates[0].attributes.password, "example-password");
});
