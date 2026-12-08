import assert from 'node:assert/strict';
import test from 'node:test';
import { complianceSummary, validateRows, type PersistedObligation } from './persistent-obligations';
const row = (id: string, due_at: string, status: PersistedObligation['status']): PersistedObligation => ({
  id, template_id: 't', machine_id: 'm', occurrence_key: id, due_at, status, completed_at: null
});
test('missed obligations count without runs; future work does not depress due-to-date compliance', () => {
  const data = [row('a','2026-12-07T09:00:00Z','outstanding'),row('b','2026-12-07T09:00:00Z','completed_on_time'),row('c','2026-12-10T09:00:00Z','outstanding')];
  const result = complianceSummary(data, new Date('2026-12-08T12:00:00Z'));
  assert.equal(result.required,3); assert.equal(result.dueAlready,2); assert.equal(result.overdue,1);
  assert.equal(result.scheduledLater,1); assert.equal(result.onTimeCompliance,50);
});
test('exclusions removed and resolutions remain in denominator', () => {
  const result = complianceSummary([row('a','2026-12-07T09:00:00Z','excluded'),row('b','2026-12-07T09:00:00Z','resolved')],new Date('2026-12-08T12:00:00Z'));
  assert.equal(result.required,1); assert.equal(result.resolved,1); assert.equal(result.overallCompletion,0);
});
test('duplicate obligation key rejected', () => {
  assert.throws(() => validateRows([row('a','2026-12-07T09:00:00Z','outstanding'),row('a','2026-12-07T09:00:00Z','outstanding')]),/Duplicate/);
});
