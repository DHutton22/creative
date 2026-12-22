import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import vm from "node:vm";
import ts from "typescript";
import { isFailed } from "../checklist/failure.ts";
import { londonDate } from "./advanced-dashboard.ts";

const source = readFileSync(new URL("../../app/api/maintenance-dashboard/route.ts", import.meta.url), "utf8");
const compiled = ts.transpileModule(source, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
}).outputText;

function route(authenticated: boolean, role: string) {
  const calls: string[] = [];
  const db = {
    auth: { getUser: async () => ({ data: { user: authenticated ? { id: "user" } : null }, error: null }) },
    from(table: string) {
      calls.push(table);
      const query = {
        select() { return this; }, eq() { return this; }, gte() { return this; }, order() { return this; }, range() { return this; },
        async single() { return { data: { role }, error: null }; },
        async overrideTypes() { return { data: [], error: null }; },
      };
      return query;
    },
  };
  const exported: Record<string, () => Promise<Response>> = {};
  vm.runInNewContext(compiled, {
    exports: exported, Date, console,
    require(name: string) {
      if (name === "@/lib/supabase/server") return { createClient: async () => db };
      if (name === "next/server") return { NextResponse: { json: (body: unknown, init?: ResponseInit) => Response.json(body, init) } };
      if (name === "@/lib/checklist/failure") return { isFailed };
      if (name === "@/lib/checklist-compliance/advanced-dashboard") return { londonDate };
      throw new Error(`Unexpected import: ${name}`);
    },
  });
  return { get: exported.GET, calls };
}

test("dashboard records require authentication and a reporting role before reading runs", async () => {
  for (const [authenticated, role, expected] of [[false, "maintenance", 401], [true, "operator", 403]] as const) {
    const handler = route(authenticated, role);
    assert.equal((await handler.get()).status, expected);
    assert.equal(handler.calls.includes("checklist_runs"), false);
    assert.equal(handler.calls.includes("checklist_answers"), false);
  }
});

test("maintenance users read checklist records with their session", async () => {
  const handler = route(true, "maintenance");
  assert.equal((await handler.get()).status, 200);
  assert.ok(handler.calls.includes("checklist_runs"));
  assert.ok(handler.calls.includes("checklist_answers"));
});
