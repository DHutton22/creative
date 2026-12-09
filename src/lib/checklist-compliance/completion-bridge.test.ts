import assert from 'node:assert/strict';
import test from 'node:test';
import { completeViaApprovedRpc, validateCompletionInput } from './completion-bridge';
const id = '11111111-1111-4111-8111-111111111111';
test('validates status and run id', () => {
  assert.equal(validateCompletionInput(id, 'completed').status, 'completed');
  assert.throws(() => validateCompletionInput('not-a-uuid', 'completed'), /runId/);
  assert.throws(() => validateCompletionInput(id, 'deleted'), /status/);
});
test('uses exactly one RPC with the authenticated client', async () => {
  const calls: unknown[] = [];
  const client = { rpc: async (name: string, args: Record<string, unknown>) => {
    calls.push([name,args]); return { data: { run: { id, status: 'completed' } }, error: null };
  } };
  const result = await completeViaApprovedRpc(client,id,'completed');
  assert.equal(result.run.status,'completed');
  assert.deepEqual(calls, [['complete_checklist_run_with_compliance', { p_run_id:id, p_status:'completed' }]]);
});
test('propagates RPC failure rather than faking completion', async () => {
  const client = { rpc: async () => ({ data: null, error: { message: 'Transaction failed' } }) };
  await assert.rejects(completeViaApprovedRpc(client,id,'completed'),/Transaction failed/);
});
