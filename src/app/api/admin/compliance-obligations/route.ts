import { createClient } from '@/lib/supabase/server';
import { createClient as createAdminClient } from '@supabase/supabase-js';
import { NextResponse } from 'next/server';
import { isValidRange } from '@/lib/checklist-compliance/advanced-dashboard';

export const dynamic = 'force-dynamic';
const PAGE_SIZE = 500;
const MAX_ROWS = 50000;

export async function GET(request: Request) {
  if (process.env.COMPLIANCE_REPORTING_ENABLED !== 'true') {
    return NextResponse.json({ error: 'Compliance integration endpoint not enabled' }, { status: 503 });
  }
  const session = await createClient();
  const { data: { user }, error: authError } = await session.auth.getUser();
  if (authError || !user) return NextResponse.json({ error: 'Not authenticated' }, { status: 401 });
  const { data: profile, error: roleError } = await session.from('users').select('role').eq('id', user.id).single();
  if (roleError || !['admin', 'supervisor', 'quality', 'maintenance'].includes(profile?.role)) {
    return NextResponse.json({ error: 'Forbidden' }, { status: 403 });
  }

  const params = new URL(request.url).searchParams;
  const from = params.get('from') ?? '';
  const to = params.get('to') ?? '';
  if (!isValidRange(from, to)) {
    return NextResponse.json({ error: 'Choose a valid date range of at most 366 days.' }, { status: 400 });
  }
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
  if (!url || !key) return NextResponse.json({ error: 'Database not configured' }, { status: 503 });
  const admin = createAdminClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });

  try {
    const rows: {
      id: string; template_id: string; machine_id: string; schedule_version_id: string;
      occurrence_key: string; nominal_date: string; due_at: string; status: string;
      completed_at: string | null; completed_run_id: string | null;
    }[] = [];
    for (let offset = 0; ; offset += PAGE_SIZE) {
      const { data, error } = await admin.from('compliance_obligations')
        .select('id,template_id,machine_id,schedule_version_id,occurrence_key,nominal_date,due_at,status,completed_at,completed_run_id')
        .gte('nominal_date', from).lte('nominal_date', to)
        .order('nominal_date').order('id').range(offset, offset + PAGE_SIZE - 1);
      if (error) throw error;
      rows.push(...data);
      if (data.length < PAGE_SIZE) break;
      if (rows.length >= MAX_ROWS) {
        return NextResponse.json({ error: 'Result exceeds reporting limit. Choose a narrower date range.' }, { status: 503 });
      }
    }

    const machineIds = [...new Set(rows.map((row) => row.machine_id))];
    const templateIds = [...new Set(rows.map((row) => row.template_id))];
    const scheduleIds = [...new Set(rows.map((row) => row.schedule_version_id))];
    const machines = new Map<string, { name: string; work_centre_id: string | null }>();
    const templates = new Map<string, string>();
    const schedules = new Map<string, string>();
    const centres = new Map<string, string>();
    const started = new Set<string>();

    for (let i = 0; i < Math.max(machineIds.length, templateIds.length, scheduleIds.length); i += 200) {
      const machineBatch = machineIds.slice(i, i + 200);
      const templateBatch = templateIds.slice(i, i + 200);
      const scheduleBatch = scheduleIds.slice(i, i + 200);
      if (machineBatch.length) {
        const { data, error } = await admin.from('machines').select('id,name,work_centre_id').in('id', machineBatch);
        if (error) throw error;
        for (const machine of data) machines.set(machine.id, { name: machine.name, work_centre_id: machine.work_centre_id });
      }
      if (templateBatch.length) {
        const { data, error } = await admin.from('checklist_templates').select('id,name').in('id', templateBatch);
        if (error) throw error;
        for (const template of data) templates.set(template.id, template.name);
      }
      if (scheduleBatch.length) {
        const { data, error } = await admin.from('compliance_schedule_versions').select('id,frequency').in('id', scheduleBatch);
        if (error) throw error;
        for (const schedule of data) schedules.set(schedule.id, schedule.frequency);
      }
    }
    const centreIds = [...new Set([...machines.values()].flatMap((machine) =>
      machine.work_centre_id ? [machine.work_centre_id] : []))];
    for (let i = 0; i < centreIds.length; i += 200) {
      const { data, error } = await admin.from('work_centres').select('id,name').in('id', centreIds.slice(i, i + 200));
      if (error) throw error;
      for (const centre of data) centres.set(centre.id, centre.name);
    }
    const outstandingIds = rows.filter((row) => row.status === 'outstanding').map((row) => row.id);
    for (let i = 0; i < outstandingIds.length; i += 200) {
      for (let offset = 0; ; offset += PAGE_SIZE) {
        const { data, error } = await admin.from('checklist_runs').select('id,obligation_id')
          .in('obligation_id', outstandingIds.slice(i, i + 200)).order('id').range(offset, offset + PAGE_SIZE - 1);
        if (error) throw error;
        for (const run of data) if (run.obligation_id) started.add(run.obligation_id);
        if (data.length < PAGE_SIZE) break;
        if (offset >= MAX_ROWS) throw new Error('Too many associated runs');
      }
    }

    const enriched = rows.map((row) => {
      const machine = machines.get(row.machine_id);
      const template = templates.get(row.template_id);
      const frequency = schedules.get(row.schedule_version_id);
      if (!machine || !template || !frequency ||
          (machine.work_centre_id && !centres.has(machine.work_centre_id))) {
        throw new Error('Missing compliance reporting metadata');
      }
      return {
        ...row,
        machine_name: machine.name,
        work_centre_id: machine.work_centre_id,
        work_centre_name: machine.work_centre_id ? centres.get(machine.work_centre_id) : 'Unassigned',
        template_name: template,
        frequency,
        started: started.has(row.id),
      };
    });
    return NextResponse.json({ rows: enriched }, { headers: { 'Cache-Control': 'no-store' } });
  } catch (error) {
    console.error('Unable to load compliance dashboard:', error);
    return NextResponse.json({ error: 'Unable to load compliance data. Contact an administrator.' }, { status: 500 });
  }
}
