import assert from 'node:assert/strict';
import test from 'node:test';
import { mapDashboardRows, summarizeDashboard, type ApiObligation } from './dashboard-records';
const row = (id: string, due_at: string, status: ApiObligation['status']): ApiObligation => ({
  id, template_id:'template-1', machine_id:'machine-1', occurrence_key:id, due_at, status, completed_at:null
});
test('missed checks count and future work does not depress due-to-date compliance', () => {
  const mapped = mapDashboardRows([row('missed','2026-12-08T09:00:00Z','outstanding'),row('future','2026-12-10T09:00:00Z','outstanding'),row('done','2026-12-08T09:00:00Z','completed_on_time')]);
  const m = summarizeDashboard(mapped,new Date('2026-12-09T12:00:00Z'));
  assert.equal(m.required,3); assert.equal(m.dueAlready,2); assert.equal(m.overdue,1); assert.equal(m.scheduledLater,1); assert.equal(m.onTimeCompliance,50);
});
test('exclusions removed; resolutions remain required', () => {
  const m=summarizeDashboard(mapDashboardRows([row('x','2026-12-08T09:00:00Z','excluded'),row('r','2026-12-08T09:00:00Z','resolved')]),new Date('2026-12-09T12:00:00Z'));
  assert.equal(m.required,1);assert.equal(m.excluded,1);assert.equal(m.resolved,1);assert.equal(m.overallCompletion,0);
});
test('rejects duplicate obligations', () => {
  assert.throws(()=>mapDashboardRows([row('x','2026-12-08T09:00:00Z','outstanding'),row('x','2026-12-08T09:00:00Z','outstanding')]),/Duplicate/);
});
