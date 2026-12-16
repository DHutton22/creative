import { createClient } from '@/lib/supabase/server';
import { NextResponse } from 'next/server';
const allowed = ['completed','aborted','in_progress'];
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
    const { runId, status } = body as { runId?: unknown; status?: unknown };
    if (typeof runId !== 'string' || typeof status !== 'string' || !allowed.includes(status)) {
      return NextResponse.json({ error: 'Invalid run or status' }, { status: 400 });
    }
    if (process.env.COMPLIANCE_COMPLETION_RPC_ENABLED === 'true') {
      const { data, error } = await db.rpc('complete_checklist_run_with_compliance', { p_run_id:runId,p_status:status });
      if (error) {
        if (error.code === '23514' && error.details?.startsWith('failure_comment_required:')) {
          try {
            const items: unknown = JSON.parse(error.details.slice('failure_comment_required:'.length));
            if (Array.isArray(items)) {
              return NextResponse.json({ error: 'Failed checklist items require comments', items }, { status: 422 });
            }
          } catch {
            console.error('Invalid failure-comment validation details');
          }
          return NextResponse.json({ error: 'Failed checklist items require comments' }, { status: 422 });
        }
        const responseStatus = error.code === '42501' ? 403 : error.code === '23514' ? 409 : error.code === '22P02' ? 400 : 500;
        const message = error.code === '23514'
          ? 'Checklist cannot be completed until its required answers and photographs are saved'
          : responseStatus === 403 ? 'Not authorised to update this checklist' : 'Completion failed';
        return NextResponse.json({ error: message }, { status: responseStatus });
      }
      if (!data?.run) return NextResponse.json({ error: 'Completion failed' }, { status: 500 });
      return NextResponse.json(data);
    }
    const updateData: { status:string; completed_at?:string } = { status };
    if (status==='completed' || status==='aborted') updateData.completed_at=new Date().toISOString();
    const { data,error }=await db.from('checklist_runs').update(updateData).eq('id',runId).select().single();
    if (error) {
      if (error.code === '23514' && error.details?.startsWith('failure_comment_required:')) {
        try {
          const items: unknown = JSON.parse(error.details.slice('failure_comment_required:'.length));
          if (Array.isArray(items)) {
            return NextResponse.json({ error: 'Failed checklist items require comments', items }, { status: 422 });
          }
        } catch {
          console.error('Invalid failure-comment validation details');
        }
        return NextResponse.json({ error: 'Failed checklist items require comments' }, { status: 422 });
      }
      return NextResponse.json({ error:error.message },{status:500});
    }
    return NextResponse.json({run:data});
  } catch (error) {
    console.error('Unable to update checklist run:', error);
    return NextResponse.json({ error:'Internal error' },{status:500});
  }
}
