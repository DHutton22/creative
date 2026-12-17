import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import vm from "node:vm";
import ts from "typescript";

const source = readFileSync(new URL("../src/app/api/admin/work-centres/route.ts", import.meta.url), "utf8");
const compiled = ts.transpileModule(source, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
}).outputText;

function route(error, role = "admin") {
  const db = {
    auth: { getUser: async () => ({ data: { user: { id: "actor" } }, error: null }) },
    from(table) {
      if (table === "users") {
        return { select: () => ({ eq: () => ({ single: async () => ({ data: { role }, error: null }) }) }) };
      }
      assert.equal(table, "work_centres");
      return { delete: () => ({ eq: async () => ({ error }) }) };
    },
  };
  const exported = {};
  vm.runInNewContext(compiled, {
    exports: exported, URL, console: { error() {} },
    require(name) {
      if (name === "@/lib/supabase/server") return { createClient: async () => db };
      if (name === "next/server") return { NextResponse: { json: (body, init) => Response.json(body, init) } };
      throw new Error(`Unexpected import: ${name}`);
    },
  });
  return () => exported.DELETE(new Request("https://example.test/api/admin/work-centres?id=centre"));
}

function foreignKey(constraint, table) {
  return {
    code: "23503",
    message: `update or delete on table "work_centres" violates foreign key constraint "${constraint}" on table "${table}"`,
  };
}

test("delete conflicts distinguish retained history and template assignments", async () => {
  for (const [constraint, table, expected] of [
    ["checklist_runs_work_centre_snapshot_fkey", "checklist_runs", /retained checklist or compliance history/],
    ["compliance_obligations_work_centre_fkey", "compliance_obligations", /retained checklist or compliance history/],
    ["checklist_templates_work_centre_fkey", "checklist_templates", /assigned to a checklist template/],
    ["user_work_centres_work_centre_id_fkey", "user_work_centres", /referenced by other records/],
    ["checklist_runs_work_centre_snapshot_fkey", "other_table", /referenced by other records/],
  ]) {
    const response = await route(foreignKey(constraint, table))();
    assert.equal(response.status, 409);
    assert.match((await response.json()).error, expected);
  }
});

test("unrecognised conflict messages stay generic and unrelated errors stay errors", async () => {
  const unknown = await route({ code: "23503", message: "unexpected conflict format" })();
  assert.equal(unknown.status, 409);
  assert.match((await unknown.json()).error, /referenced by other records/);

  const failure = await route({ code: "42501", message: "permission denied" })();
  assert.equal(failure.status, 500);
  assert.equal((await failure.json()).error, "permission denied");

  assert.equal((await route(null)()).status, 200);
  assert.equal((await route(null, "operator")()).status, 403);
});
