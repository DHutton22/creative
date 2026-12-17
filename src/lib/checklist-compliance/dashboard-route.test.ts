import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';
import ts from 'typescript';
import { isValidRange } from './advanced-dashboard.ts';

const source = readFileSync(new URL('../../app/api/admin/compliance-obligations/route.ts', import.meta.url), 'utf8');
const compiled = ts.transpileModule(source, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
}).outputText;

function route({ authenticated = true, role = 'admin', enabled = true } = {}) {
  let privilegedClients = 0;
  const calls: string[] = [];
  const bounds: string[] = [];
  const data: Record<string, object[]> = {
    compliance_obligations: [{
      id: 'obligation', machine_id: 'machine', template_id: 'template', schedule_version_id: 'schedule',
      occurrence_key: 'one', nominal_date: '2026-12-09', due_at: '2026-12-09T09:00:00Z',
      status: 'outstanding', completed_at: null, completed_run_id: null, work_centre_id: 'centre',
    }],
    machines: [{ id: 'machine', name: 'Press 1', work_centre_id: 'other-centre' }],
    checklist_templates: [{ id: 'template', name: 'Safety' }],
    compliance_schedule_versions: [{ id: 'schedule', frequency: 'daily' }],
    work_centres: [{ id: 'centre', name: 'Press' }],
    checklist_runs: [],
  };
  const admin = {
    from(table: string) {
      calls.push(table);
      const query = {
        select() { return this; },
        gte(column: string, value: string) { bounds.push(`gte:${column}:${value}`); return this; },
        lte(column: string, value: string) { bounds.push(`lte:${column}:${value}`); return this; },
        order() { return this; }, in() { return this; },
        async range() { return { data: data[table], error: null }; },
        then(resolve: (result: { data: object[]; error: null }) => unknown) {
          return Promise.resolve({ data: data[table], error: null }).then(resolve);
        },
      };
      return query;
    },
  };
  const session = {
    auth: { getUser: async () => ({ data: { user: authenticated ? { id: 'user' } : null }, error: null }) },
    from: () => ({ select: () => ({ eq: () => ({ single: async () => ({ data: { role }, error: null }) }) }) }),
  };
  const exported: Record<string, (request: Request) => Promise<Response>> = {};
  vm.runInNewContext(compiled, {
    exports: exported,
    process: { env: { COMPLIANCE_REPORTING_ENABLED: enabled ? 'true' : 'false', NEXT_PUBLIC_SUPABASE_URL: 'https://local.invalid', SUPABASE_SERVICE_ROLE_KEY: 'test-only' } },
    URL, Date, console: { error() {} },
    require: (name: string) => {
      if (name === '@/lib/supabase/server') return { createClient: async () => session };
      if (name === '@supabase/supabase-js') return { createClient: () => { privilegedClients++; return admin; } };
      if (name === 'next/server') return { NextResponse: { json: (body: unknown, init?: ResponseInit) => Response.json(body, init) } };
      if (name === '@/lib/checklist-compliance/advanced-dashboard') return { isValidRange };
      throw new Error(`Unexpected import: ${name}`);
    },
  });
  return { get: exported.GET, calls, bounds, data, privilegedClients: () => privilegedClients };
}

const request = (query = 'from=2026-12-09&to=2026-12-09') =>
  new Request(`https://example.test/api/admin/compliance-obligations?${query}`);

test('reporting rejects disabled, unauthenticated and unauthorized requests before privileged access', async () => {
  for (const [options, status] of [
    [{ enabled: false }, 503], [{ authenticated: false }, 401], [{ role: 'operator' }, 403],
  ] as const) {
    const handler = route(options);
    assert.equal((await handler.get(request())).status, status);
    assert.equal(handler.privilegedClients(), 0);
  }
});

test('reporting rejects unbounded dates before privileged access', async () => {
  const handler = route();
  assert.equal((await handler.get(request('from=2024-01-01&to=2026-01-01'))).status, 400);
  assert.equal(handler.privilegedClients(), 0);
});

test('authorized report enriches scheduled obligations without manufacturing counts', async () => {
  const handler = route();
  const response = await handler.get(request());
  assert.equal(response.status, 200);
  const body = await response.json();
  assert.equal(body.rows.length, 1);
  assert.equal(body.rows[0].machine_name, 'Press 1');
  assert.equal(body.rows[0].work_centre_name, 'Press');
  assert.equal(body.rows[0].template_name, 'Safety');
  assert.equal(body.rows[0].frequency, 'daily');
  assert.equal(body.rows[0].started, false);
  assert.ok(handler.calls.includes('compliance_obligations'));
  assert.deepEqual(handler.bounds, ['gte:nominal_date:2026-12-09', 'lte:nominal_date:2026-12-09']);
});

test('historical obligations without a recorded snapshot remain unknown', async () => {
  const handler = route();
  (handler.data.compliance_obligations[0] as { work_centre_id: string | null }).work_centre_id = null;
  const response = await handler.get(request());
  const body = await response.json();
  assert.equal(body.rows[0].work_centre_id, null);
  assert.equal(body.rows[0].work_centre_name, 'Unknown');
});
