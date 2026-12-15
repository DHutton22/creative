import assert from 'node:assert/strict';
import test from 'node:test';
import {
  dashboardStatus, emptyFilters, filterDashboardRows, groupDashboardRows, isValidRange,
  mapAdvancedRows, presetRange, summarizeAdvanced, type DashboardRow,
} from './advanced-dashboard.ts';

const now = new Date('2026-12-09T12:00:00Z');
const row = (id: string, patch: Partial<DashboardRow> = {}): DashboardRow => ({
  id, template_id: 'template', machine_id: 'machine', occurrence_key: id,
  nominal_date: '2026-12-09', due_at: '2026-12-09T09:00:00Z',
  status: 'outstanding', completed_at: null, completed_run_id: null,
  schedule_version_id: 'schedule', machine_name: 'Press 1', work_centre_id: 'press',
  work_centre_name: 'Press', template_name: 'Safety', frequency: 'daily', started: false,
  ...patch,
});

test('missed and overdue remain required; late completion never counts on time', () => {
  const rows = [
    row('done', { status: 'completed_on_time' }),
    row('late', { status: 'completed_late' }),
    row('missed'),
    row('overdue', { started: true }),
    row('upcoming', { due_at: '2026-12-10T09:00:00Z' }),
    row('excluded', { status: 'excluded' }),
  ];
  const summary = summarizeAdvanced(mapAdvancedRows(rows), now);
  assert.equal(summary.required, 5);
  assert.equal(summary.dueAlready, 4);
  assert.equal(summary.onTimeCompliance, 25);
  assert.equal(summary.overallCompletion, 50);
  assert.equal(summary.completedLate, 1);
  assert.equal(summary.outstanding, 3);
  assert.equal(summary.overdue, 2);
  assert.equal(summary.missed, 1);
  assert.equal(dashboardStatus(rows[2], now), 'missed');
  assert.equal(dashboardStatus(rows[3], now), 'overdue');
});

test('machine, work centre, checklist, frequency and status filters compose', () => {
  const rows = [
    row('one'),
    row('two', { machine_id: 'm2', machine_name: 'Press 2', started: true }),
    row('three', { work_centre_id: 'cnc', work_centre_name: 'CNC', template_id: 'quality', frequency: 'weekly' }),
  ];
  assert.deepEqual(filterDashboardRows(rows, { ...emptyFilters, machine: 'm2', workCentre: 'press', status: 'overdue' }, now).map((r) => r.id), ['two']);
  assert.deepEqual(filterDashboardRows(rows, { ...emptyFilters, workCentre: 'cnc', template: 'quality', frequency: 'weekly' }, now).map((r) => r.id), ['three']);
  assert.equal(filterDashboardRows(rows, { ...emptyFilters, status: 'overdue' }, now).length, 3);
});

test('empty data has no misleading percentage and duplicate rows fail', () => {
  assert.equal(summarizeAdvanced([], now).onTimeCompliance, null);
  assert.deepEqual(groupDashboardRows([], 'machine', now), []);
  assert.throws(() => mapAdvancedRows([row('same'), row('same')]), /Duplicate/);
  assert.throws(() => mapAdvancedRows([row('one'), row('two', { occurrence_key: 'one' })]), /Duplicate/);
});

test('preset dates use London calendar and custom ranges reject invalid and excessive dates', () => {
  assert.deepEqual(presetRange('this-week', now), { from: '2026-12-07', to: '2026-12-13' });
  assert.deepEqual(presetRange('last-week', now), { from: '2026-11-30', to: '2026-12-06' });
  assert.deepEqual(presetRange('this-month', now), { from: '2026-12-01', to: '2026-12-31' });
  assert.deepEqual(presetRange('today', new Date('2026-06-30T23:30:00Z')), { from: '2026-07-01', to: '2026-07-01' });
  assert.equal(isValidRange('2026-02-30', '2026-03-01'), false);
  assert.equal(isValidRange('2025-01-01', '2026-02-01'), false);
  assert.equal(isValidRange('2026-12-10', '2026-12-09'), false);
});
