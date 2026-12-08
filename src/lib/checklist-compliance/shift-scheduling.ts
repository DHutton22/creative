/** Pure scheduling helpers. No database access. All times are Europe/London local. */
export type IsoWeekday = 1 | 2 | 3 | 4 | 5 | 6 | 7;
export interface OperatingShift {
  id: string;
  startTime: string; // HH:mm
  endTime: string;   // HH:mm; earlier than start means next day
  weekdays: IsoWeekday[];
  active?: boolean;
}
export interface ShiftOccurrence {
  key: string;
  shiftId: string;
  localStartDate: string;
  dueAt: string; // ISO UTC instant
}
const zone = 'Europe/London';
const pad = (n: number) => String(n).padStart(2, '0');
function parseDate(value: string): Date {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) throw new Error('Invalid YYYY-MM-DD date');
  const d = new Date(`${value}T00:00:00Z`);
  if (!Number.isFinite(d.getTime()) || d.toISOString().slice(0, 10) !== value) throw new Error('Invalid calendar date');
  return d;
}
function addDays(value: string, days: number): string {
  const d = parseDate(value); d.setUTCDate(d.getUTCDate() + days); return d.toISOString().slice(0, 10);
}
function parseTime(value: string): number {
  if (!/^([01]\d|2[0-3]):[0-5]\d$/.test(value)) throw new Error('Invalid HH:mm time');
  return Number(value.slice(0, 2)) * 60 + Number(value.slice(3, 5));
}
function localParts(instant: Date) {
  const fields = new Intl.DateTimeFormat('en-GB', { timeZone: zone, year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }).formatToParts(instant);
  const v = Object.fromEntries(fields.map(x => [x.type, x.value]));
  return { date: `${v.year}-${v.month}-${v.day}`, time: `${v.hour}:${v.minute}` };
}
/** DST gaps advance to the first valid minute; overlaps choose the later instant. */
export function londonDueInstant(localDate: string, localTime: string): string {
  parseDate(localDate); parseTime(localTime);
  const wall = Date.parse(`${localDate}T${localTime}:00Z`);
  const candidates: number[] = [];
  // London offset is UTC+0 or UTC+1. Scan both possibilities.
  for (const offsetMinutes of [0, 60]) {
    const instant = wall - offsetMinutes * 60_000;
    const parts = localParts(new Date(instant));
    if (parts.date === localDate && parts.time === localTime) candidates.push(instant);
  }
  if (candidates.length) return new Date(Math.max(...candidates)).toISOString();
  // Spring-forward gap: first valid local minute at/after requested wall time.
  for (let delta = 1; delta <= 120; delta++) {
    const shifted = new Date(wall + delta * 60_000);
    const nextDate = shifted.toISOString().slice(0, 10);
    const nextTime = `${pad(shifted.getUTCHours())}:${pad(shifted.getUTCMinutes())}`;
    const instant = [0, 60].map(o => shifted.getTime() - o * 60_000)
      .find(ms => { const p = localParts(new Date(ms)); return p.date === nextDate && p.time === nextTime; });
    if (instant !== undefined) return new Date(instant).toISOString();
  }
  throw new Error('Unable to resolve local time');
}
/** Fixed schedule: month offsets are always measured from original anchor, preventing drift. */
export function fixedMonthDueDate(anchor: string, intervalMonths: number, occurrenceNumber: number): string {
  const date = parseDate(anchor);
  if (!Number.isInteger(intervalMonths) || intervalMonths <= 0 || !Number.isInteger(occurrenceNumber) || occurrenceNumber < 0) throw new Error('Invalid interval');
  const y = date.getUTCFullYear(), m = date.getUTCMonth(), day = date.getUTCDate();
  const target = new Date(Date.UTC(y, m + intervalMonths * occurrenceNumber, 1));
  const last = new Date(Date.UTC(target.getUTCFullYear(), target.getUTCMonth() + 1, 0)).getUTCDate();
  target.setUTCDate(Math.min(day, last));
  return target.toISOString().slice(0, 10);
}
/** Generate one occurrence per configured shift and operating day. No implicit shifts. */
export function generateShiftOccurrences(templateId: string, machineId: string, from: string, to: string, shifts: OperatingShift[]): ShiftOccurrence[] {
  parseDate(from); parseDate(to);
  if (from > to) throw new Error('Invalid date range');
  const result: ShiftOccurrence[] = [];
  for (let date = from; date <= to; date = addDays(date, 1)) {
    const day = parseDate(date).getUTCDay();
    const isoDay = (day === 0 ? 7 : day) as IsoWeekday;
    for (const shift of shifts) {
      if (shift.active === false || !shift.weekdays.includes(isoDay)) continue;
      const overnight = parseTime(shift.endTime) <= parseTime(shift.startTime);
      const endDate = overnight ? addDays(date, 1) : date;
      result.push({ key: `${templateId}:${machineId}:${date}:${shift.id}`, shiftId: shift.id, localStartDate: date, dueAt: londonDueInstant(endDate, shift.endTime) });
    }
  }
  return result.sort((a, b) => a.dueAt.localeCompare(b.dueAt) || a.key.localeCompare(b.key));
}
