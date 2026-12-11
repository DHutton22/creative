import { createClient } from '@/lib/supabase/server';
import { createClient as createAdminClient } from '@supabase/supabase-js';
import { NextResponse } from 'next/server';
export const dynamic = 'force-dynamic';
export async function GET() {
  if (process.env.COMPLIANCE_REPORTING_ENABLED !== 'true') return NextResponse.json({ error:'Compliance integration endpoint not enabled' },{status:503});
  const session=await createClient();
  const {data:{user},error:authError}=await session.auth.getUser();
  if (authError || !user) return NextResponse.json({error:'Not authenticated'},{status:401});
  const {data:profile,error:roleError}=await session.from('users').select('role').eq('id',user.id).single();
  if (roleError || !['admin','supervisor','quality','maintenance'].includes(profile?.role)) return NextResponse.json({error:'Forbidden'},{status:403});
  const url=process.env.NEXT_PUBLIC_SUPABASE_URL,key=process.env.SUPABASE_SERVICE_ROLE_KEY;
  if (!url || !key) return NextResponse.json({error:'Database not configured'},{status:503});
  const admin=createAdminClient(url,key,{auth:{persistSession:false,autoRefreshToken:false}});
  const pageSize=500;let from=0;const rows:unknown[]=[];
  for (;;) {
    const {data,error}=await admin.from('compliance_obligations').select('id,template_id,machine_id,occurrence_key,due_at,status,completed_at,completed_run_id').order('id').range(from,from+pageSize-1);
    if(error) return NextResponse.json({error:'Unable to load obligations'},{status:500});
    rows.push(...(data||[]));
    if(!data || data.length<pageSize) break;
    from+=pageSize;
    if(from>=50000) return NextResponse.json({error:'Result exceeds reporting limit'},{status:503});
  }
  return NextResponse.json({rows},{headers:{'Cache-Control':'no-store'}});
}
