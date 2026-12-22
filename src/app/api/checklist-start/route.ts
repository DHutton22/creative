import { createClient } from '@/lib/supabase/server';
import { NextResponse } from 'next/server';
export async function GET() {
  const db = await createClient();
  const { data: { user }, error: authError } = await db.auth.getUser();
  if (authError || !user) return NextResponse.json({ error: 'Not authenticated' }, { status: 401 });
  const [machines, templates, folders] = await Promise.all([
    db.from('machines').select('id, name, manufacturer, model, work_centre_id').order('name'),
    db.from('checklist_templates').select('id, name, type, machine_id, work_centre_id, frequency, folder_id').eq('status','active').order('name'),
    db.from('checklist_folders').select('id, name, parent_id').order('name'),
  ]);
  if (machines.error || templates.error || folders.error) return NextResponse.json({ error: 'Unable to load checklists' }, { status: 500 });
  return NextResponse.json({ machines: machines.data || [], templates: templates.data || [], folders: folders.data || [] });
}
export async function POST(request: Request) {
  try {
    const db = await createClient();
    const { data: { user }, error: authError } = await db.auth.getUser();
    if (authError || !user) return NextResponse.json({ error: 'Not authenticated' }, { status: 401 });
    let body: unknown;
    try {
      body = await request.json();
    } catch {
      return NextResponse.json({ error: 'Invalid JSON body' }, { status: 400 });
    }
    if (!body || typeof body !== 'object' || Array.isArray(body)) {
      return NextResponse.json({ error: 'Invalid request body' }, { status: 400 });
    }
    const { templateId, machineId, dueDate, jobNumber } = body as {
      templateId?: unknown;
      machineId?: unknown;
      dueDate?: unknown;
      jobNumber?: unknown;
    };
    if (typeof templateId !== 'string' || typeof machineId !== 'string') {
      return NextResponse.json({ error: 'templateId and machineId are required' }, { status: 400 });
    }
    if ((dueDate != null && typeof dueDate !== 'string') || (jobNumber != null && typeof jobNumber !== 'string')) {
      return NextResponse.json({ error: 'Invalid dueDate or jobNumber' }, { status: 400 });
    }
    if (process.env.COMPLIANCE_START_RPC_ENABLED === 'true') {
      const { data, error } = await db.rpc('start_checklist_run_with_compliance', { p_template_id:templateId,p_machine_id:machineId,p_job_number:jobNumber ?? null,p_due_date:dueDate ?? null });
      if (error) {
        const status = error.code === '42501' ? 403 : ['22023', '22P02'].includes(error.code ?? '') ? 400 : 500;
        return NextResponse.json({ error: status === 403 ? 'Not authorised to start this checklist' : 'Unable to start checklist' }, { status });
      }
      if (!data || typeof data.runId !== 'string') return NextResponse.json({ error: 'Unable to start checklist' }, { status: 500 });
      return NextResponse.json({ runId: data.runId });
    }
    const { data, error } = await db.from('checklist_runs').insert({ template_id:templateId,machine_id:machineId,user_id:user.id,status:'in_progress',started_at:new Date().toISOString(),due_date:dueDate ?? null,job_number:jobNumber ?? null }).select('id').single();
    if (error) return NextResponse.json({ error: error.message }, { status: 500 });
    return NextResponse.json({ runId: data.id });
  } catch (error) {
    console.error('Unable to start checklist:', error);
    return NextResponse.json({ error: 'Internal error' }, { status: 500 });
  }
}
