import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import vm from "node:vm";
import ts from "typescript";

const source = readFileSync(new URL("../../app/api/checklist-status/route.ts", import.meta.url), "utf8");
const compiled = ts.transpileModule(source, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
}).outputText;

function route(role: string | null, profileError = false, authenticated = true) {
  const calls: string[] = [];
  const db = {
    auth: { getUser: async () => ({ data: { user: authenticated ? { id: "actor" } : null }, error: null }) },
    from(table: string) {
      calls.push(table);
      if (table === "users") return {
        select: () => ({ eq: () => ({ single: async () => ({
          data: role ? { role } : null, error: profileError ? new Error("unavailable") : null,
        }) }) }),
      };
      return {
        select() { return this; }, in() { return this; }, order() { return this; },
        range() { return this; },
        async overrideTypes() { return { data: [], error: null }; },
      };
    },
  };
  const exported: Record<string, (request: Request) => Promise<Response>> = {};
  vm.runInNewContext(compiled, {
    exports: exported, URL, Date, console: { error() {}, log() {} },
    require(name: string) {
      if (name === "@/lib/supabase/server") return { createClient: async () => db };
      if (name === "next/server") return { NextResponse: { json: (body: unknown, init?: ResponseInit) => Response.json(body, init) } };
      throw new Error(`Unexpected import: ${name}`);
    },
  });
  return { get: exported.GET, calls };
}

test("status reporting rejects unauthorized users before reading runs or employee activity", async () => {
  for (const [role, profileError, authenticated, expected] of [
    ["operator", false, true, 403], ["maintenance", false, true, 403],
    [null, false, true, 403], ["admin", true, true, 403], [null, false, false, 401],
  ] as const) {
    const handler = route(role, profileError, authenticated);
    const response = await handler.get(new Request("https://example.test/api/checklist-status?activity=true"));
    assert.equal(response.status, expected);
    assert.equal(handler.calls.includes("checklist_runs"), false);
    assert.equal(handler.calls.includes("activity_log"), false);
  }
});

test("admins and supervisors can read their RLS-visible status report", async () => {
  for (const role of ["admin", "supervisor"]) {
    const handler = route(role);
    const response = await handler.get(new Request("https://example.test/api/checklist-status"));
    assert.equal(response.status, 200);
    assert.ok(handler.calls.includes("checklist_runs"));
  }
});
