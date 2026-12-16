import { NextResponse } from 'next/server';
import { createClient } from '@supabase/supabase-js';
export const dynamic = 'force-dynamic';
/** Internal scheduler. Off until production rollout and secrets are approved. */
export async function GET(request: Request) {
  if (process.env.COMPLIANCE_GENERATOR_ENABLED !== 'true') return NextResponse.json({error:'Disabled'},{status:503});
  const secret=process.env.CRON_SECRET;
  if(!secret || request.headers.get('authorization')!==`Bearer ${secret}`) return NextResponse.json({error:'Unauthorised'},{status:401});
  const url=process.env.NEXT_PUBLIC_SUPABASE_URL;
  const key=process.env.SUPABASE_SERVICE_ROLE_KEY;
  if(!url || !key) return NextResponse.json({error:'Not configured'},{status:503});
  const db=createClient(url,key,{auth:{persistSession:false,autoRefreshToken:false}});
  const now=new Date();
  const parts=new Intl.DateTimeFormat('en-GB',{timeZone:'Europe/London',year:'numeric',month:'2-digit',day:'2-digit'}).formatToParts(now);
  const field=(type:string)=>parts.find(p=>p.type===type)?.value ?? '';
  const today=`${field('year')}-${field('month')}-${field('day')}`;
  const firstDay=new Date(`${today}T00:00:00.000Z`);
  firstDay.setUTCDate(firstDay.getUTCDate()-30);
  const from=firstDay.toISOString().slice(0,10);
  const {data,error}=await db.rpc('generate_compliance_obligations',{p_from:from,p_to:today});
  if(error){console.error('[compliance-generate]',error);return NextResponse.json({error:'Generation failed'},{status:500});}
  return NextResponse.json({generated:data},{headers:{'Cache-Control':'no-store'}});
}
