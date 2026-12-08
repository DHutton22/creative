import { NextRequest, NextResponse } from 'next/server';
import { createClient as createSessionClient } from '@/lib/supabase/server';
import { createClient } from '@supabase/supabase-js';
import { complianceSummary, validateRows, type PersistedObligation } from '@/lib/checklist-compliance/persistent-obligations';

export const dynamic = 'force-dynamic';
const permitted = new Set(['admin','supervisor','quality','maintenance']);

/** Read-only endpoint. Deliberately disabled unless explicitly configured on a NON-PRODUCTION test deployment. */
export async function GET(request: NextRequest) {
  if (process.env.COMPLIANCE_TEST_API_ENABLED !== 'true' || process.env.VERCEL_ENV === 'production') {
    return NextResponse.json({ error: 'Compliance integration endpoint not enabled' }, { status: 503 });
  }
  try {
    const session = await createSessionClient();
    const { data: { user }, error: userError } = await session.auth.getUser();
    if (userError || !user) return NextResponse.json({ error: 'Not authenticated' }, { status: 401 });
    const { data: profile, error: roleError } = await session.from('users').select('role').eq('id', user.id).single();
    if (roleError || !permitted.has(profile?.role)) return NextResponse.json({ error: 'Forbidden' }, { status: 403 });
    const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
    const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
    if (!url || !key) return NextResponse.json({ error: 'Test database not configured' }, { status: 503 });
    const admin = createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });
    const machineId = request.nextUrl.searchParams.get('machineId');
    let query = admin.from('compliance_obligations')
      .select('id,template_id,machine_id,occurrence_key,due_at,status,completed_at')
      .order('due_at', { ascending: false }).limit(500);
    if (machineId) query = query.eq('machine_id', machineId);
    const { data, error } = await query;
    if (error) return NextResponse.json({ error: 'Unable to load test obligations' }, { status: 500 });
    const rows = validateRows((data ?? []) as PersistedObligation[]);
    return NextResponse.json({ source: 'test-database', rows, metrics: complianceSummary(rows, new Date()) }, { headers: { 'Cache-Control': 'no-store' } });
  } catch {
    return NextResponse.json({ error: 'Unable to load test obligations' }, { status: 500 });
  }
}
