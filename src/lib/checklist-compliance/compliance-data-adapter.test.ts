import assert from 'node:assert/strict';
import test from 'node:test';
import { mapPersistedObligations, summarizePersistedObligations, type PersistedObligation } from './compliance-data-adapter';
const row = (id: string, due_at: string, status: PersistedObligation['status']): PersistedObligation => ({
  id, template_id: 't1', machine_id: 'm1', occurrence_key: id, due_at, status, completed_at: null
});
test('counts missed checks with no runs and separates future obligations', () => {
  const rows = [row('a','2026-12-07T09:00:00Z','outstanding'),row('b','2026-12-09T09:00:00Z','outstanding'),row('c','2026-12-07T09:00:00Z','completed_on_time')];
  const result = summarizePersistedObligations(rows, new Date('2026-12-08T12:00:00Z'));
  assert.equal(result.overdue, 1);
  assert.equal(result.scheduledLater, 1);
  assert.equal(result.onTimeCompliance, 50);
  assert.equal(result.overallCompletion, 50);
});
test('exclusions are omitted from required denominator', () => {
  const result = summarizePersistedObligations([row('a','2026-12-07T09:00:00Z','excluded')],new Date('2026-12-08T12:00:00Z'));
  assert.equal(result.required, 0);
  assert.equal(result.onTimeCompliance, null);
});
test('rejects duplicate keys', () => {
  assert.throws(() => mapPersistedObligations([row('a','2026-12-07T09:00:00Z','outstanding'),row('a','2026-12-07T09:00:00Z','outstanding')]),/Duplicate/);
});
