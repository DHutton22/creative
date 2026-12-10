import { createClient } from '@/lib/supabase/server';
import { NextResponse } from 'next/server';
const allowed = ['completed','aborted','in_progress'];
export async function POST(request: Request) {
  try {
    const db = await createClient();
    const { data: { user }, error: authError } = await db.auth.getUser();
    if (authError || !user) return NextResponse.json({ error: 'Not authenticated' }, { status: 401 });
    const { runId,status } = await request.json();
    if (!runId || !status || !allowed.includes(status)) return NextResponse.json({ error: 'Invalid run or status' }, { status: 400 });
    if (process.env.COMPLIANCE_COMPLETION_RPC_ENABLED === 'true') {
      const { data, error } = await db.rpc('complete_checklist_run_with_compliance', { p_run_id:runId,p_status:status });
      if (error || !data?.run) return NextResponse.json({ error: 'Completion failed' }, { status: 500 });
      return NextResponse.json(data);
    }
    const updateData: { status:string; completed_at?:string } = { status };
    if (status==='completed' || status==='aborted') updateData.completed_at=new Date().toISOString();
    const { data,error }=await db.from('checklist_runs').update(updateData).eq('id',runId).select().single();
    if (error) return NextResponse.json({ error:error.message },{status:500});
    return NextResponse.json({run:data});
  } catch { return NextResponse.json({ error:'Internal error' },{status:500}); }
}
