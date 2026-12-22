import { createClient } from '@/lib/supabase/server';
import { createClient as createAdminClient } from '@supabase/supabase-js';
import { NextResponse } from 'next/server';
import { isValidRange } from '@/lib/checklist-compliance/advanced-dashboard';
import { projectDailyDates, projectInitialWeeklyDate } from '@/lib/checklist-compliance/maintenance-dashboard';

export const dynamic = 'force-dynamic';
const PAGE_SIZE = 500;
const MAX_ROWS = 50000;
type ScheduleAssignment = {
  id: string; machine_id: string; effective_from: string; effective_until: string | null;
  compliance_schedule_versions: {
    template_id: string; frequency: string; schedule_mode: string; anchor_date: string;
    effective_from: string; effective_until: string | null; operating_weekdays: number[];
  };
};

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
  const maintenance = params.get('maintenance') === 'true';
  const from = params.get('from') ?? '';
  const to = params.get('to') ?? '';
  if (!isValidRange(from, to)) {
    return NextResponse.json({ error: 'Choose a valid date range of at most 366 days.' }, { status: 400 });
  }
  if (maintenance && Date.parse(`${to}T00:00:00Z`) - Date.parse(`${from}T00:00:00Z`) > 6 * 86400000) {
    return NextResponse.json({ error: 'Choose a range of at most seven days.' }, { status: 400 });
  }
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
  if (!url || !key) return NextResponse.json({ error: 'Database not configured' }, { status: 503 });
  const admin = createAdminClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });

  try {
    const visibleMachines = new Map<string, { name: string; work_centre_id: string | null }>();
    const visibleTemplates = new Map<string, { name: string; work_centre_id: string | null }>();
    const visibleCentres = new Map<string, string>();
    if (maintenance) {
      for (const table of ['machines', 'checklist_templates'] as const) {
        for (let offset = 0; ; offset += PAGE_SIZE) {
          let query = session.from(table).select('id,name,work_centre_id').order('id').range(offset, offset + PAGE_SIZE - 1);
          if (table === 'checklist_templates') query = query.eq('type', 'maintenance');
          const { data, error } = await query;
          if (error) throw error;
          for (const row of data) {
            (table === 'machines' ? visibleMachines : visibleTemplates).set(row.id, row);
          }
          for (let offset = 0; ; offset += PAGE_SIZE) {
            const { data, error } = await session.from('work_centres').select('id,name').order('id').range(offset, offset + PAGE_SIZE - 1);
            if (error) throw error;
            for (const centre of data) visibleCentres.set(centre.id, centre.name);
            if (data.length < PAGE_SIZE) break;
            if (offset + PAGE_SIZE >= MAX_ROWS) throw new Error('Too many visible work centres');
          }
          if (data.length < PAGE_SIZE) break;
          if (offset + PAGE_SIZE >= MAX_ROWS) throw new Error('Too many visible records');
        }
      }
    }
    const rows: {
      id: string; template_id: string; machine_id: string; schedule_version_id: string;
      occurrence_key: string; nominal_date: string; due_at: string; status: string;
      completed_at: string | null; completed_run_id: string | null;
      work_centre_id: string | null;
      schedule_machine_id?: string;
    }[] = [];
    const existingOccurrences = new Set<string>();
    for (let offset = 0; ; offset += PAGE_SIZE) {
      let query = admin.from('compliance_obligations')
        .select('id,template_id,machine_id,schedule_version_id,schedule_machine_id,occurrence_key,nominal_date,due_at,status,completed_at,completed_run_id,work_centre_id');
      query = maintenance
        ? query.or(`status.eq.outstanding,and(nominal_date.gte.${from},nominal_date.lte.${to})`)
        : query.gte('nominal_date', from).lte('nominal_date', to);
      const { data, error } = await query.order('nominal_date').order('id').range(offset, offset + PAGE_SIZE - 1);
      if (error) throw error;
      if (maintenance) {
        for (const row of data) {
          if (row.nominal_date >= from && row.nominal_date <= to) {
            existingOccurrences.add(`${row.schedule_machine_id}:${row.nominal_date}`);
          }
        }
      }
      rows.push(...(maintenance
        ? data.filter(row => visibleMachines.has(row.machine_id) && visibleTemplates.has(row.template_id) &&
          (!row.work_centre_id || visibleCentres.has(row.work_centre_id)))
        : data));
      if (data.length < PAGE_SIZE) break;
      if (offset + PAGE_SIZE >= MAX_ROWS) {
        return NextResponse.json({ error: 'Result exceeds reporting limit. Choose a narrower date range.' }, { status: 503 });
      }
    }

    const machineIds = [...new Set(rows.map((row) => row.machine_id))];
    const templateIds = [...new Set(rows.map((row) => row.template_id))];
    const scheduleIds = [...new Set(rows.map((row) => row.schedule_version_id))];
    const machines = new Map<string, { name: string }>();
    const templates = new Map<string, string>();
    const schedules = new Map<string, string>();
    const centres = new Map<string, string>();
    if (maintenance) {
      for (const [id, name] of visibleCentres) centres.set(id, name);
    }
    const started = new Set<string>();

    for (let i = 0; i < Math.max(machineIds.length, templateIds.length, scheduleIds.length); i += 200) {
      const machineBatch = machineIds.slice(i, i + 200);
      const templateBatch = templateIds.slice(i, i + 200);
      const scheduleBatch = scheduleIds.slice(i, i + 200);
      if (machineBatch.length) {
        const { data, error } = await admin.from('machines').select('id,name').in('id', machineBatch);
        if (error) throw error;
        for (const machine of data) machines.set(machine.id, { name: machine.name });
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
    const centreIds = [...new Set(rows.flatMap((row) =>
      row.work_centre_id ? [row.work_centre_id] : []))];
    for (let i = 0; !maintenance && i < centreIds.length; i += 200) {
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
          (row.work_centre_id && !centres.has(row.work_centre_id))) {
        throw new Error('Missing compliance reporting metadata');
      }
      return {
        ...row,
        machine_name: machine.name,
        work_centre_name: row.work_centre_id ? centres.get(row.work_centre_id) : 'Unknown',
        template_name: template,
        frequency,
        started: started.has(row.id),
      };
    });
    const projections: { id: string; nominal_date: string; machine_id: string; machine_name: string; template_id: string; template_name: string; work_centre_id: string | null; work_centre_name: string; frequency: string }[] = [];
    let projectionsUnavailable = false;
    if (maintenance) try {
      const weekly: { assignment: { id: string; machine_id: string; effective_from: string; effective_until: string | null }; schedule: { template_id: string; frequency: string; schedule_mode: string; anchor_date: string; effective_from: string; effective_until: string | null } }[] = [];
      for (let offset = 0; ; offset += PAGE_SIZE) {
        const { data, error } = await admin.from('compliance_schedule_machines')
          .select('id,machine_id,effective_from,effective_until,compliance_schedule_versions!inner(template_id,frequency,schedule_mode,anchor_date,effective_from,effective_until,operating_weekdays)')
          .order('id').range(offset, offset + PAGE_SIZE - 1).overrideTypes<ScheduleAssignment[], { merge: false }>();
        if (error) throw error;
        for (const assignment of data) {
          const schedule = assignment.compliance_schedule_versions;
          const machine = visibleMachines.get(assignment.machine_id);
          const template = visibleTemplates.get(schedule.template_id);
          if (!machine || !template) continue;
          if (schedule.frequency === 'weekly' && schedule.schedule_mode === 'previous_completion') weekly.push({ assignment, schedule });
          for (const date of projectDailyDates(schedule, assignment, from, to, existingOccurrences)) {
            const centre = template.work_centre_id && template.work_centre_id === machine.work_centre_id ? template.work_centre_id : null;
            if (centre && !visibleCentres.has(centre)) continue;
            projections.push({ id: `${assignment.id}:${date}`, nominal_date: date, machine_id: assignment.machine_id,
              machine_name: machine.name, template_id: schedule.template_id, template_name: template.name,
              work_centre_id: centre, work_centre_name: centre ? centres.get(centre) ?? 'Unknown' : 'Unknown', frequency: 'daily' });
          }
        }
        if (data.length < PAGE_SIZE) break;
        if (offset + PAGE_SIZE >= MAX_ROWS) throw new Error('Too many schedule assignments');
      }
      const existingAssignments = new Set<string>();
      for (let index = 0; index < weekly.length; index += 200) {
        const ids = weekly.slice(index, index + 200).map(item => item.assignment.id);
        for (let offset = 0; ; offset += PAGE_SIZE) {
          const { data, error } = await admin.from('compliance_obligations').select('id,schedule_machine_id')
            .in('schedule_machine_id', ids).order('id').range(offset, offset + PAGE_SIZE - 1);
          if (error) throw error;
          for (const row of data) existingAssignments.add(row.schedule_machine_id);
          if (data.length < PAGE_SIZE) break;
          if (offset + PAGE_SIZE >= MAX_ROWS) throw new Error('Too many weekly obligations');
        }
      }
      for (const { assignment, schedule } of weekly) {
        const date = projectInitialWeeklyDate(schedule, assignment, from, to, existingAssignments);
        if (!date) continue;
        const machine = visibleMachines.get(assignment.machine_id)!;
        const template = visibleTemplates.get(schedule.template_id)!;
        const centre = template.work_centre_id && template.work_centre_id === machine.work_centre_id ? template.work_centre_id : null;
        if (centre && !visibleCentres.has(centre)) continue;
        projections.push({ id: `${assignment.id}:${date}`, nominal_date: date, machine_id: assignment.machine_id,
          machine_name: machine.name, template_id: schedule.template_id, template_name: template.name,
          work_centre_id: centre, work_centre_name: centre ? centres.get(centre) ?? 'Unknown' : 'Unknown', frequency: 'weekly' });
      }
    } catch (error) {
      console.error('Unable to calculate maintenance schedule estimates:', error);
      projections.length = 0;
      projectionsUnavailable = true;
    }
    return NextResponse.json({ rows: enriched, ...(maintenance ? { projections, projectionsUnavailable } : {}) }, { headers: { 'Cache-Control': 'no-store' } });
  } catch (error) {
    console.error('Unable to load compliance dashboard:', error);
    return NextResponse.json({ error: 'Unable to load compliance data. Contact an administrator.' }, { status: 500 });
  }
}
