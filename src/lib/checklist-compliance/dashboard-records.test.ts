import assert from 'node:assert/strict';
import test from 'node:test';
import { mapDashboardRows, summarizeDashboard, type ApiObligation } from './dashboard-records.ts';
const row = (id: string, due_at: string, status: ApiObligation['status']): ApiObligation => ({
  id, template_id:'template-1', machine_id:'machine-1', occurrence_key:id, due_at, status, completed_at:null
});
test('missed checks count and future work does not depress due-to-date compliance', () => {
  const mapped = mapDashboardRows([row('missed','2026-12-08T09:00:00Z','outstanding'),row('future','2026-12-10T09:00:00Z','outstanding'),row('done','2026-12-08T09:00:00Z','completed_on_time'),row('late','2026-12-08T09:00:00Z','completed_late')]);
  const m = summarizeDashboard(mapped,new Date('2026-12-09T12:00:00Z'));
  assert.equal(m.required,4); assert.equal(m.dueAlready,3); assert.equal(m.overdue,1); assert.equal(m.scheduledLater,1); assert.equal(m.completedLate,1); assert.equal(m.onTimeCompliance,33); assert.equal(m.overallCompletion,67);
});
test('exclusions removed; resolutions remain required', () => {
  const m=summarizeDashboard(mapDashboardRows([row('x','2026-12-08T09:00:00Z','excluded'),row('r','2026-12-08T09:00:00Z','resolved')]),new Date('2026-12-09T12:00:00Z'));
  assert.equal(m.required,1);assert.equal(m.excluded,1);assert.equal(m.resolved,1);assert.equal(m.overallCompletion,0);
});
test('rejects duplicate obligations', () => {
  assert.throws(()=>mapDashboardRows([row('x','2026-12-08T09:00:00Z','outstanding'),row('x','2026-12-08T09:00:00Z','outstanding')]),/Duplicate/);
});
test('rejects invalid dates and statuses instead of hiding malformed database rows', () => {
  assert.throws(() => mapDashboardRows([{...row('invalid','not-a-date','outstanding')}]), /Invalid/);
  assert.throws(() => mapDashboardRows([{...row('invalid','2026-12-08T09:00:00Z','outstanding'),status:'pending'}]), /Invalid/);
});
test('counts early completions and all outstanding work without lowering due-to-date rates', () => {
  const m = summarizeDashboard(mapDashboardRows([
    row('early','2026-12-10T09:00:00Z','completed_on_time'),
    row('future','2026-12-10T09:00:00Z','outstanding'),
    row('boundary','2026-12-09T12:00:00Z','outstanding'),
  ]), new Date('2026-12-09T12:00:00Z'));
  assert.equal(m.completedOnTime, 1);
  assert.equal(m.outstanding, 2);
  assert.equal(m.overdue, 0);
  assert.equal(m.onTimeCompliance, 0);
});
