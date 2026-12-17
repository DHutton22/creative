'use client';

import { Suspense, useEffect, useMemo, useState } from 'react';
import Link from 'next/link';
import { useSearchParams } from 'next/navigation';
import {
  dashboardStatus, emptyFilters, filterDashboardRows, groupDashboardRows, isValidRange,
  mapAdvancedRows, presetRange, statusDescription, summarizeAdvanced,
  type DashboardFilters, type DashboardRow,
} from '@/lib/checklist-compliance/advanced-dashboard';
import styles from './page.module.css';

const presets = [
  ['today', 'Today'], ['yesterday', 'Yesterday'], ['this-week', 'This week'],
  ['last-week', 'Last week'], ['this-month', 'This month'], ['custom', 'Custom range'],
];
const statuses = [
  ['completed_on_time', 'Completed on time'], ['completed_late', 'Completed late'],
  ['all_outstanding', 'All outstanding'], ['outstanding', 'Outstanding (not overdue)'], ['overdue', 'Overdue (including missed)'],
  ['missed', 'Missed (never started)'], ['resolved', 'Resolved'], ['excluded', 'Excluded'],
];

function options(rows: DashboardRow[], kind: 'machine' | 'workCentre' | 'template' | 'frequency') {
  const entries = new Map<string, string>();
  for (const row of rows) {
    if (kind === 'machine') entries.set(row.machine_id, row.machine_name);
    if (kind === 'workCentre') entries.set(row.work_centre_id ?? 'unassigned', row.work_centre_name);
    if (kind === 'template') entries.set(row.template_id, row.template_name);
    if (kind === 'frequency') entries.set(row.frequency, row.frequency);
  }
  return [...entries].sort((a, b) => a[1].localeCompare(b[1]));
}

function colour(status: string) {
  if (status === 'completed_on_time') return styles.green;
  if (status === 'overdue' || status === 'missed') return styles.red;
  if (status === 'outstanding' || status === 'completed_late') return styles.amber;
  return styles.neutral;
}

function ProgressList({ title, groups, onSelect }: {
  title: string;
  groups: ReturnType<typeof groupDashboardRows>;
  onSelect?: (id: string) => void;
}) {
  return <section className={styles.panel} aria-label={title}>
    <h2>{title}</h2>
    {!groups.length ? <p className={styles.muted}>No obligations in this selection.</p> :
      <div className={styles.comparisons}>{groups.map((group) => {
        const content = <>
          <span className={styles.comparisonLabel}>{group.label}</span>
          <span className={styles.bar} aria-hidden="true"><span style={{ width: `${group.onTimeCompliance ?? 0}%` }} /></span>
          <strong>{group.onTimeCompliance === null ? '—' : `${group.onTimeCompliance}%`}</strong>
          <small>{group.dueAlready} due</small>
        </>;
        return onSelect
          ? <button className={styles.comparison} key={group.id} onClick={() => onSelect(group.id)}>{content}</button>
          : <div className={styles.comparison} key={group.id}>{content}</div>;
      })}</div>}
  </section>;
}

function ComplianceDashboard() {
  const search = useSearchParams();
  const initialFrom = search.get('from') ?? '';
  const initialTo = search.get('to') ?? '';
  const hasInitialRange = isValidRange(initialFrom, initialTo);
  const [now, setNow] = useState(() => new Date());
  const [preset, setPreset] = useState(hasInitialRange ? 'custom' : 'this-week');
  const [range, setRange] = useState(() => hasInitialRange
    ? { from: initialFrom, to: initialTo } : presetRange('this-week', new Date()));
  const [filters, setFilters] = useState<DashboardFilters>(() => ({
    machine: search.get('machine') ?? '', workCentre: search.get('workCentre') ?? '',
    template: search.get('template') ?? '', frequency: search.get('frequency') ?? '',
    status: search.get('status') ?? '',
  }));
  const [result, setResult] = useState<{ key: string; rows: DashboardRow[]; error: string } | null>(null);
  const [page, setPage] = useState(1);

  useEffect(() => {
    const timer = window.setInterval(() => setNow(new Date()), 60000);
    return () => window.clearInterval(timer);
  }, []);

  useEffect(() => {
    const params = new URLSearchParams({ from: range.from, to: range.to });
    Object.entries(filters).forEach(([key, value]) => { if (value) params.set(key, value); });
    window.history.replaceState(null, '', `${window.location.pathname}?${params}`);
  }, [range, filters]);

  useEffect(() => {
    if (!isValidRange(range.from, range.to)) return;
    const controller = new AbortController();
    const key = new URLSearchParams(range).toString();
    fetch(`/api/admin/compliance-obligations?${key}`, {
      cache: 'no-store', credentials: 'same-origin', signal: controller.signal,
    }).then(async (response) => {
      const body = await response.json();
      if (!response.ok) throw new Error(body.error || 'Unable to load compliance data');
      if (!Array.isArray(body.rows)) throw new Error('Invalid compliance response');
      if (!controller.signal.aborted) setResult({ key, rows: mapAdvancedRows(body.rows), error: '' });
    }).catch((failure: unknown) => {
      if (controller.signal.aborted) return;
      setResult({ key, rows: [], error: failure instanceof Error ? failure.message : 'Unable to load compliance data' });
    });
    return () => controller.abort();
  }, [range]);

  const loading = result?.key !== new URLSearchParams(range).toString();
  const error = result?.error ?? '';
  const rows = useMemo(() => result?.rows ?? [], [result]);
  const filtered = useMemo(() => filterDashboardRows(rows, filters, now), [rows, filters, now]);
  const stats = useMemo(() => summarizeAdvanced(filtered, now), [filtered, now]);
  const machines = useMemo(() => groupDashboardRows(filtered, 'machine', now), [filtered, now]);
  const centres = useMemo(() => groupDashboardRows(filtered, 'workCentre', now), [filtered, now]);
  const trend = useMemo(() => groupDashboardRows(filtered, 'date', now), [filtered, now]);
  const overdue = useMemo(() => filtered.filter((row) => ['overdue', 'missed'].includes(dashboardStatus(row, now)))
    .sort((a, b) => a.due_at.localeCompare(b.due_at)), [filtered, now]);
  const history = useMemo(() => [...filtered].sort((a, b) => b.due_at.localeCompare(a.due_at)), [filtered]);
  const pages = Math.max(1, Math.ceil(history.length / 20));
  const currentPage = Math.min(page, pages);
  const setFilter = (key: keyof DashboardFilters, value: string) => {
    setFilters((current) => ({ ...current, [key]: value }));
    setPage(1);
  };
  const choosePreset = (value: string) => {
    setPreset(value);
    if (value !== 'custom') setRange(presetRange(value, now));
    setPage(1);
  };
  const reset = () => {
    setFilters(emptyFilters);
    setPreset('this-week');
    setRange(presetRange('this-week', now));
    setPage(1);
  };
  const validRange = isValidRange(range.from, range.to);
  const cards = [
    { label: 'On-time compliance', value: stats.onTimeCompliance === null ? '—' : `${stats.onTimeCompliance}%`, detail: `${stats.dueAlready} checks due`, status: '' },
    { label: 'Completed on time', value: stats.completedOnTime, detail: 'Green — on time', status: 'completed_on_time' },
    { label: 'Completed late', value: stats.completedLate, detail: 'Not counted as on time', status: 'completed_late' },
    { label: 'Outstanding', value: stats.outstanding, detail: 'Includes overdue checks', status: 'all_outstanding' },
    { label: 'Overdue', value: stats.overdue, detail: 'Includes missed checks', status: 'overdue' },
    { label: 'Missed', value: stats.missed, detail: 'Overdue, never started', status: 'missed' },
    { label: 'Total required', value: stats.required, detail: `${stats.excluded} excluded`, status: '' },
  ];

  return <div className={styles.dashboard}>
    <header className={styles.heading}>
      <div><p className={styles.eyebrow}>Manufacturing overview</p><h1>Checklist compliance</h1>
        <p>Scheduled obligations, including checks that were never started. Work centres reflect the recorded assignment at generation, not the machine&apos;s current location.</p></div>
      <span className={styles.readonly}>Read-only reporting</span>
    </header>

    <section className={styles.panel} aria-label="Dashboard filters">
      <div className={styles.filterHeading}><div><h2>Filters</h2><p>Dates use the London schedule calendar.</p></div>
        <button className={styles.secondaryButton} onClick={reset}>Reset filters</button></div>
      <div className={styles.filters}>
        <label>Period<select value={preset} onChange={(event) => choosePreset(event.target.value)}>{presets.map(([value, label]) => <option value={value} key={value}>{label}</option>)}</select></label>
        <label>From<input type="date" value={range.from} onChange={(event) => { setPreset('custom'); setRange({ ...range, from: event.target.value }); setPage(1); }} /></label>
        <label>To<input type="date" value={range.to} onChange={(event) => { setPreset('custom'); setRange({ ...range, to: event.target.value }); setPage(1); }} /></label>
        {(['machine', 'workCentre', 'template', 'frequency'] as const).map((kind) =>
          <label key={kind}>{({ machine: 'Machine', workCentre: 'Work centre', template: 'Checklist', frequency: 'Frequency' })[kind]}
            <select value={filters[kind]} onChange={(event) => setFilter(kind, event.target.value)}>
              <option value="">All</option>
              {options(rows, kind).map(([id, label]) => <option value={id} key={id}>{label}</option>)}
            </select>
          </label>)}
        <label>Status<select value={filters.status} onChange={(event) => setFilter('status', event.target.value)}>
          <option value="">All</option>{statuses.map(([id, label]) => <option value={id} key={id}>{label}</option>)}
        </select></label>
      </div>
      {!validRange && <p role="alert" className={styles.error}>Choose a valid date range of at most 366 days.</p>}
    </section>

    {!validRange ? null : loading ? <p role="status" className={styles.panel}>Loading compliance data…</p> :
      error ? <p role="alert" className={`${styles.panel} ${styles.error}`}>{error}</p> : <>
        <div className={styles.summary} aria-label="Compliance summary">
          {cards.map((card) => <button key={card.label} className={styles.card} onClick={() => {
            if (card.status) setFilter('status', card.status);
            document.getElementById('obligations')?.scrollIntoView({ behavior: 'smooth' });
          }}>
            <span>{card.label}</span><strong>{card.value}</strong><small>{card.detail}</small>
          </button>)}
        </div>
        <p className={styles.note}>On-time compliance = on-time completions ÷ required checks due as of {new Intl.DateTimeFormat('en-GB', { dateStyle: 'medium', timeStyle: 'short', timeZone: 'Europe/London' }).format(now)}. Future checks and exclusions are not in the denominator; resolved checks remain required. A dash means no checks are due.</p>
        <div className={styles.charts}>
          <ProgressList title="Compliance trend by scheduled date" groups={trend} />
          <ProgressList title="Machines" groups={machines} onSelect={(id) => setFilter('machine', id)} />
          <ProgressList title="Work centres" groups={centres} onSelect={(id) => setFilter('workCentre', id)} />
        </div>
        <section className={styles.panel}>
          <h2>Overdue inspections <span className={styles.count}>{overdue.length}</span></h2>
          {overdue.length === 0 ? <p className={styles.muted}>No overdue inspections in this selection.</p> :
            <ul className={styles.overdueList}>{overdue.slice(0, 10).map((row) => <li key={row.id}>
              <div><strong>{row.machine_name}</strong><span>{row.template_name} · {row.nominal_date}</span></div>
              <span className={`${styles.badge} ${colour(dashboardStatus(row, now))}`}>{statusDescription(dashboardStatus(row, now))}</span>
            </li>)}</ul>}
          {overdue.length > 10 && <button className={styles.secondaryButton} onClick={() => { setFilter('status', 'overdue'); document.getElementById('obligations')?.scrollIntoView(); }}>View all overdue</button>}
        </section>
        <section className={styles.panel} id="obligations">
          <div className={styles.filterHeading}><div><h2>Obligations &amp; completion history</h2><p>{history.length} matching checks</p></div></div>
          {history.length === 0 ? <p className={styles.muted}>No obligations match these filters.</p> :
            <div className={styles.rows}>{history.slice((currentPage - 1) * 20, currentPage * 20).map((row) => {
              const status = dashboardStatus(row, now);
              return <article className={styles.row} key={row.id}>
                <div><strong>{row.machine_name}</strong><span>{row.work_centre_name} · {row.template_name} · {row.frequency}</span><span>Occurrence: {row.occurrence_key}</span></div>
                <div><span>Due {new Intl.DateTimeFormat('en-GB', { dateStyle: 'medium', timeStyle: 'short', timeZone: 'Europe/London' }).format(new Date(row.due_at))}</span>
                  {row.completed_at && <span>Completed {new Intl.DateTimeFormat('en-GB', { dateStyle: 'medium', timeStyle: 'short', timeZone: 'Europe/London' }).format(new Date(row.completed_at))}</span>}</div>
                <span className={`${styles.badge} ${colour(status)}`}>{statusDescription(status)}</span>
                {row.completed_run_id && <Link href={`/checklists/${encodeURIComponent(row.completed_run_id)}`}>View inspection</Link>}
              </article>;
            })}</div>}
          {pages > 1 && <div className={styles.pagination}><button className={styles.secondaryButton} disabled={currentPage === 1} onClick={() => setPage(currentPage - 1)}>Previous</button><span>Page {currentPage} of {pages}</span><button className={styles.secondaryButton} disabled={currentPage === pages} onClick={() => setPage(currentPage + 1)}>Next</button></div>}
        </section>
      </>}
  </div>;
}

export default function ComplianceLivePage() {
  return <Suspense fallback={<p role="status">Loading compliance dashboard…</p>}><ComplianceDashboard /></Suspense>;
}
