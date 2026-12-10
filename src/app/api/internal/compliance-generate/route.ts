import { NextResponse } from 'next/server';
import { createClient } from '@supabase/supabase-js';
export const dynamic = 'force-dynamic';
/** Internal scheduler. Requires a private CRON_SECRET and server-only service role. */
export async function GET(request: Request) {
  if (process.env.COMPLIANCE_GENERATOR_ENABLED !== 'true') return NextResponse.json({ error: 'Disabled' }, { status: 503 });
  const secret = process.env.CRON_SECRET;
  if (!secret || request.headers.get('authorization') !== `Bearer ${secret}`) return NextResponse.json({ error: 'Unauthorised' }, { status: 401 });
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
  if (!url || !key) return NextResponse.json({ error: 'Not configured' }, { status: 503 });
  const client = createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });
  const today = new Intl.DateTimeFormat('en-CA', { timeZone: 'Europe/London', year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date());
  const { data, error } = await client.rpc('generate_compliance_obligations', { p_from: today, p_to: today });
  if (error) { console.error('[compliance-generate] failed', error); return NextResponse.json({ error: 'Generation failed' }, { status: 500 }); }
  return NextResponse.json({ generated: data }, { headers: { 'Cache-Control': 'no-store' } });
}
