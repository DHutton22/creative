import { createClient } from '@/lib/supabase/server';
import { NextResponse } from 'next/server';
export async function GET() {
  const db = await createClient();
  const { data: { user }, error: authError } = await db.auth.getUser();
  if (authError || !user) return NextResponse.json({ error: 'Not authenticated' }, { status: 401 });
  const [machines, templates] = await Promise.all([
    db.from('machines').select('id, name, manufacturer, model').order('name'),
    db.from('checklist_templates').select('id, name, type, machine_id, frequency').eq('status','active').order('name'),
  ]);
  if (machines.error || templates.error) return NextResponse.json({ error: 'Unable to load checklists' }, { status: 500 });
  return NextResponse.json({ machines: machines.data || [], templates: templates.data || [] });
}
export async function POST(request: Request) {
  try {
    const db = await createClient();
    const { data: { user }, error: authError } = await db.auth.getUser();
    if (authError || !user) return NextResponse.json({ error: 'Not authenticated' }, { status: 401 });
    const { templateId, machineId, dueDate, jobNumber } = await request.json();
    if (!templateId || !machineId) return NextResponse.json({ error: 'templateId and machineId required' }, { status: 400 });
    if (process.env.COMPLIANCE_START_RPC_ENABLED === 'true') {
      const { data, error } = await db.rpc('start_checklist_run_with_compliance', { p_template_id:templateId,p_machine_id:machineId,p_job_number:jobNumber ?? null });
      if (error || !data || typeof data.runId !== 'string') return NextResponse.json({ error: 'Unable to start checklist' }, { status: 500 });
      return NextResponse.json({ runId: data.runId });
    }
    const { data, error } = await db.from('checklist_runs').insert({ template_id:templateId,machine_id:machineId,user_id:user.id,status:'in_progress',started_at:new Date().toISOString(),due_date:dueDate ?? null,job_number:jobNumber ?? null }).select('id').single();
    if (error) return NextResponse.json({ error: error.message }, { status: 500 });
    return NextResponse.json({ runId: data.id });
  } catch { return NextResponse.json({ error: 'Internal error' }, { status: 500 }); }
}
