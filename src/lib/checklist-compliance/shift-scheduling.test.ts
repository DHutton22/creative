import { strict as assert } from 'node:assert';
import { test } from 'node:test';
import { fixedMonthDueDate, generateShiftOccurrences, londonDueInstant } from './shift-scheduling';

test('fixed month end does not drift', () => {
  assert.equal(fixedMonthDueDate('2027-01-31', 1, 1), '2027-02-28');
  assert.equal(fixedMonthDueDate('2027-01-31', 1, 2), '2027-03-31');
  assert.equal(fixedMonthDueDate('2024-02-29', 12, 1), '2025-02-28');
});
test('London DST gap and overlap', () => {
  assert.equal(londonDueInstant('2026-03-29', '01:30'), '2026-03-29T01:00:00.000Z');
  assert.equal(londonDueInstant('2026-10-25', '01:30'), '2026-10-25T01:30:00.000Z');
});
test('every shift generates only configured weekdays and handles overnight shifts', () => {
  const rows = generateShiftOccurrences('t1', 'm1', '2026-12-04', '2026-12-06', [
    { id: 'day', startTime: '08:00', endTime: '16:00', weekdays: [1,2,3,4,5] },
    { id: 'night', startTime: '22:00', endTime: '06:00', weekdays: [1,2,3,4,5] },
  ]);
  assert.equal(rows.length, 2);
  assert.equal(new Set(rows.map(x => x.key)).size, 2);
  assert.equal(rows.find(x => x.shiftId === 'night')?.dueAt, '2026-12-05T06:00:00.000Z');
});
test('no shifts means no every-shift obligations', () => {
  assert.deepEqual(generateShiftOccurrences('t1','m1','2026-12-04','2026-12-04',[]), []);
});
