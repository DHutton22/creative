/**
 * Opt-in bridge for an approved, authenticated database completion RPC.
 * Never call this unless the RPC has been deployed and verified.
 * No privileged key is used here: the caller supplies the cookie-session client.
 */
export type CompletionStatus = 'completed' | 'aborted' | 'in_progress';
export type CompletionResult = { run: Record<string, unknown> };
export interface SessionDatabase {
  rpc(name: string, args: Record<string, unknown>): PromiseLike<{
    data: Record<string, unknown> | null;
    error: { message: string } | null;
  }>;
}
export function validateCompletionInput(runId: unknown, status: unknown):
  { runId: string; status: CompletionStatus } {
  if (typeof runId !== 'string' || !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(runId)) {
    throw new Error('Valid runId is required');
  }
  if (status !== 'completed' && status !== 'aborted' && status !== 'in_progress') {
    throw new Error('Invalid status');
  }
  return { runId, status };
}
export async function completeViaApprovedRpc(client: SessionDatabase, runId: string, status: CompletionStatus): Promise<CompletionResult> {
  const validated = validateCompletionInput(runId, status);
  const { data, error } = await client.rpc('complete_checklist_run_with_compliance', {
    p_run_id: validated.runId,
    p_status: validated.status,
  });
  if (error) throw new Error(error.message);
  if (!data || typeof data !== 'object' || !data.run || typeof data.run !== 'object' || Array.isArray(data.run)) {
    throw new Error('Completion RPC returned an unexpected result');
  }
  return { run: data.run as Record<string, unknown> };
}
