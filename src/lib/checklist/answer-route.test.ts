import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import vm from "node:vm";
import ts from "typescript";

const source = readFileSync(new URL("../../app/api/checklist-answers/route.ts", import.meta.url), "utf8");
const compiled = ts.transpileModule(source, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
}).outputText;

function route(authenticated: boolean, code?: string) {
  const calls: { name: string; args: Record<string, unknown> }[] = [];
  const client = {
    auth: { getUser: async () => ({ data: { user: authenticated ? { id: "operator" } : null }, error: null }) },
    rpc: async (name: string, args: Record<string, unknown>) => {
      calls.push({ name, args });
      return code ? { data: null, error: { code } } :
        { data: { stage2_revision: "revision", stage2_write_id: args.p_write_id }, error: null };
    },
  };
  const exported: Record<string, (request: Request) => Promise<Response>> = {};
  vm.runInNewContext(compiled, {
    exports: exported,
    require: (name: string) => {
      if (name === "@/lib/supabase/server") return { createClient: async () => client };
      if (name === "next/server") return { NextResponse: { json: (body: unknown, init?: ResponseInit) => Response.json(body, init) } };
      throw new Error(`Unexpected import: ${name}`);
    },
    console: { error() {} },
  });
  return { post: exported.POST, calls };
}

function request(body: unknown): Request {
  return new Request("https://example.test/api/checklist-answers", {
    method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body),
  });
}

const answer = {
  runId: "run", sectionId: "section", itemId: "item", value: false,
  comment: "note", photoUrl: "photo", expectedRevision: "old", writeId: "write",
};

test("answer saves require authentication and a revision-aware request", async () => {
  const unauthenticated = route(false);
  assert.equal((await unauthenticated.post(request(answer))).status, 401);
  assert.equal(unauthenticated.calls.length, 0);
  const authenticated = route(true);
  assert.equal((await authenticated.post(request({ ...answer, writeId: null }))).status, 400);
  assert.equal(authenticated.calls.length, 0);
});

test("answer save forwards the complete snapshot and maps stale writes to conflict", async () => {
  const success = route(true);
  assert.equal((await success.post(request(answer))).status, 200);
  assert.equal(success.calls[0].name, "stage2_save_checklist_answer");
  assert.equal(success.calls[0].args.p_expected_revision, "old");
  assert.equal(success.calls[0].args.p_comment, "note");
  assert.equal(success.calls[0].args.p_photo_url, "photo");
  const stale = route(true, "40001");
  assert.equal((await stale.post(request(answer))).status, 409);
});
