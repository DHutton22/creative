import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { randomBytes } from "node:crypto";

const workdir = process.env.WC_SUPABASE_WORKDIR;
assert.ok(workdir, "A disposable Supabase Local workdir is required");

const status = JSON.parse(execFileSync("supabase", [
  "status", "--workdir", workdir, "-o", "json",
], { encoding: "utf8" }));
const apiUrl = new URL(status.API_URL);
assert.ok(["127.0.0.1", "localhost"].includes(apiUrl.hostname));
assert.equal(apiUrl.port, "54321");
assert.ok(status.ANON_KEY && status.SERVICE_ROLE_KEY);

async function request(path, { token, method = "GET", body, prefer } = {}) {
  const response = await fetch(new URL(path, apiUrl), {
    method,
    headers: {
      apikey: status.ANON_KEY,
      ...(token ? { Authorization: `Bearer ${token}` } : {}),
      ...(body ? { "Content-Type": "application/json" } : {}),
      ...(prefer ? { Prefer: prefer } : {}),
    },
    ...(body ? { body: JSON.stringify(body) } : {}),
    signal: AbortSignal.timeout(20000),
  });
  const text = await response.text();
  return { status: response.status, body: text ? JSON.parse(text) : null };
}

const password = `${randomBytes(24).toString("hex")}aA1!`;
async function createUser(email) {
  const created = await request("/auth/v1/admin/users", {
    method: "POST",
    token: status.SERVICE_ROLE_KEY,
    body: { email, password, email_confirm: true },
  });
  assert.equal(created.status, 200, "Synthetic Auth user creation failed");
  assert.match(created.body.id, /^[0-9a-f-]{36}$/);

  const login = await request("/auth/v1/token?grant_type=password", {
    method: "POST",
    body: { email, password },
  });
  assert.equal(login.status, 200, "Synthetic Auth password sign-in failed");
  assert.ok(login.body.access_token);
  assert.equal(login.body.user.id, created.body.id);
  return { id: created.body.id, token: login.body.access_token };
}

const operator = await createUser("work-centre-api-a@example.com");
const other = await createUser("work-centre-api-b@example.com");

const psql = ["-X", "-v", "ON_ERROR_STOP=1"];
execFileSync("psql", [...psql, "-f", "supabase/work_centre_ownership.sql"], { stdio: "inherit" });
execFileSync("psql", [
  ...psql, "-v", `operator=${operator.id}`, "-v", `other=${other.id}`,
], {
  stdio: ["pipe", "inherit", "inherit"],
  input: `
INSERT INTO public.users (id, email, name, role) VALUES
  (:'operator', 'work-centre-api-a@example.com', 'API operator', 'operator'),
  (:'other', 'work-centre-api-b@example.com', 'Other API operator', 'operator')
ON CONFLICT (id) DO NOTHING;
INSERT INTO public.work_centres (id, name, created_at, updated_at) VALUES
  ('b1000000-0000-4000-8000-000000000001', 'API centre', now(), now()),
  ('b1000000-0000-4000-8000-000000000002', 'API other centre', now(), now());
INSERT INTO public.machines (id, name, status, risk_category, created_at, updated_at, work_centre_id)
VALUES ('b2000000-0000-4000-8000-000000000001', 'API machine', 'available', 'normal',
  now(), now(), 'b1000000-0000-4000-8000-000000000001');
INSERT INTO public.checklist_templates
  (id, name, type, status, json_definition, version, created_at, updated_at, work_centre_id)
VALUES ('b3000000-0000-4000-8000-000000000001', 'API checklist', 'safety', 'active',
  '{"sections":[]}', 1, now(), now(), 'b1000000-0000-4000-8000-000000000001');
GRANT SELECT ON public.users, public.machines, public.checklist_templates TO authenticated;
GRANT SELECT, INSERT, UPDATE ON public.checklist_runs TO authenticated;
CREATE POLICY wc_api_users ON public.users
  FOR SELECT TO authenticated USING (id = auth.uid());
CREATE POLICY wc_api_machines ON public.machines
  FOR SELECT TO authenticated USING (true);
CREATE POLICY wc_api_templates ON public.checklist_templates
  FOR SELECT TO authenticated USING (true);
NOTIFY pgrst, 'reload schema';
`,
});

const machine = "b2000000-0000-4000-8000-000000000001";
const template = "b3000000-0000-4000-8000-000000000001";
const centre = "b1000000-0000-4000-8000-000000000001";
let postgrestReady = false;
for (let attempt = 0; attempt < 20; attempt++) {
  const result = await request("/rest/v1/checklist_runs?select=id&limit=1", { token: operator.token });
  if (result.status === 200) {
    postgrestReady = true;
    break;
  }
  await new Promise((resolve) => setTimeout(resolve, 500));
}
assert.ok(postgrestReady, "PostgREST did not reload the checklist schema");

const invalidJwt = await request("/rest/v1/checklist_runs?select=id", { token: "invalid.jwt.token" });
assert.equal(invalidJwt.status, 401, "PostgREST did not reject an invalid JWT");

const direct = await request("/rest/v1/checklist_runs", {
  token: operator.token,
  method: "POST",
  prefer: "return=representation",
  body: {
    template_id: template,
    machine_id: machine,
    user_id: operator.id,
    status: "in_progress",
    started_at: new Date().toISOString(),
    work_centre_id: "b1000000-0000-4000-8000-000000000002",
  },
});
assert.equal(direct.status, 201, "Direct PostgREST checklist start failed");
assert.equal(direct.body[0].work_centre_id, centre, "Direct insert did not record the authoritative centre");

const rpc = await request("/rest/v1/rpc/start_checklist_run_with_compliance", {
  token: operator.token,
  method: "POST",
  body: { p_template_id: template, p_machine_id: machine },
});
assert.equal(rpc.status, 200, "PostgREST checklist start RPC failed");
assert.match(rpc.body.runId, /^[0-9a-f-]{36}$/);

const rpcRun = await request(`/rest/v1/checklist_runs?id=eq.${rpc.body.runId}&select=work_centre_id`, {
  token: operator.token,
});
assert.equal(rpcRun.status, 200);
assert.deepEqual(rpcRun.body, [{ work_centre_id: centre }]);

const otherRead = await request(`/rest/v1/checklist_runs?id=eq.${direct.body[0].id}&select=id`, {
  token: other.token,
});
assert.equal(otherRead.status, 200);
assert.deepEqual(otherRead.body, [], "RLS exposed another user's checklist");

const impersonation = await request("/rest/v1/checklist_runs", {
  token: other.token,
  method: "POST",
  body: {
    template_id: template,
    machine_id: machine,
    user_id: operator.id,
    status: "in_progress",
    started_at: new Date().toISOString(),
  },
});
assert.equal(impersonation.status, 403, "RLS allowed an impersonated checklist start");

const mutation = await request(`/rest/v1/checklist_runs?id=eq.${direct.body[0].id}`, {
  token: operator.token,
  method: "PATCH",
  body: { work_centre_id: null },
});
assert.ok(mutation.status >= 400, "The recorded work centre was mutable");
const persisted = await request(`/rest/v1/checklist_runs?id=eq.${direct.body[0].id}&select=work_centre_id`, {
  token: operator.token,
});
assert.equal(persisted.status, 200);
assert.deepEqual(persisted.body, [{ work_centre_id: centre }]);
console.log("PASS: synthetic Auth/JWT and PostgREST checklist ownership and RLS");
