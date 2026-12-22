"use client";

import { useEffect, useState } from "react";
import Link from "next/link";
import { londonDate, mapAdvancedRows, presetRange, type DashboardRow } from "@/lib/checklist-compliance/advanced-dashboard";
import { daysOverdue, maintenanceGroups, maintenanceStatus, weekDates, type Projection } from "@/lib/checklist-compliance/maintenance-dashboard";
import { matchesSearch } from "@/lib/checklist/browse";
import styles from "./page.module.css";

type Machine = { id: string; name: string; serial_number: string | null; manufacturer: string | null; model: string | null; work_centre_id: string | null };
type Centre = { id: string; name: string };
type RecordRun = { id: string; work_centre_id: string | null; completed_at: string | null; checklist_templates: { name: string }; machines: { name: string } | null; work_centres: { name: string } | null };
type Failure = { run: RecordRun; item: string; comment: string | null; recorded_at: string };
type Result<T> = { data: T | null; error: string | null };
const initial = <T,>(): Result<T> => ({ data: null, error: null });
const displayDate = (value: string) => new Intl.DateTimeFormat("en-GB", { dateStyle: "medium", timeZone: "Europe/London" }).format(new Date(value));
const displayTime = (value: string) => new Intl.DateTimeFormat("en-GB", { dateStyle: "medium", timeStyle: "short", timeZone: "Europe/London" }).format(new Date(value));

async function getJson(url: string) {
  const response = await fetch(url, { cache: "no-store" });
  const data = await response.json();
  if (!response.ok) throw new Error(data.error || "Unable to load data");
  return data;
}

function Notice({ result }: { result: Result<unknown> }) {
  return result.error ? <p role="alert" className={styles.error}>{result.error}</p> : !result.data ? <p>Loading...</p> : null;
}

function CheckLink({ machine, template, children }: { machine: string; template: string; children: React.ReactNode }) {
  return <Link href={`/checklists/new?machineId=${encodeURIComponent(machine)}&templateId=${encodeURIComponent(template)}`}>{children}</Link>;
}

export default function MaintenanceDashboard() {
  const [now, setNow] = useState<Date | null>(null);
  const [report, setReport] = useState<Result<{ rows: DashboardRow[]; projections: Projection[]; projectionsUnavailable: boolean }>>(initial);
  const [records, setRecords] = useState<Result<{ completed: RecordRun[]; failures: Failure[] }>>(initial);
  const [equipment, setEquipment] = useState<Result<{ machines: Machine[]; workCentres: Centre[] }>>(initial);
  const [centre, setCentre] = useState("");
  const [search, setSearch] = useState("");

  useEffect(() => {
    const current = new Date();
    setNow(current);
    const { from, to } = presetRange("this-week", current);
    getJson(`/api/admin/compliance-obligations?maintenance=true&from=${from}&to=${to}`)
      .then(data => setReport({ data: { rows: mapAdvancedRows(data.rows), projections: data.projections, projectionsUnavailable: data.projectionsUnavailable }, error: null }))
      .catch(error => setReport({ data: null, error: `Schedule unavailable: ${error.message}` }));
    getJson("/api/maintenance-dashboard")
      .then(data => setRecords({ data, error: null }))
      .catch(error => setRecords({ data: null, error: `Checklist records unavailable: ${error.message}` }));
    getJson("/api/work-centres")
      .then(data => setEquipment({ data, error: null }))
      .catch(error => setEquipment({ data: null, error: `Equipment unavailable: ${error.message}` }));
  }, []);

  if (!now) return <p>Loading maintenance dashboard...</p>;
  const inCentre = (id: string | null) => !centre || (id ?? "unknown") === centre;
  const groups = maintenanceGroups((report.data?.rows ?? []).filter(row => inCentre(row.work_centre_id)), now);
  const projections = (report.data?.projections ?? []).filter(row => inCentre(row.work_centre_id) && row.nominal_date >= londonDate(now));
  const completed = (records.data?.completed ?? []).filter(run => inCentre(run.work_centre_id));
  const failures = (records.data?.failures ?? []).filter(failure => inCentre(failure.run.work_centre_id));
  const centres = equipment.data?.workCentres ?? [];
  const machines = (equipment.data?.machines ?? []).filter(machine => inCentre(machine.work_centre_id) &&
    matchesSearch(search, machine.name, machine.serial_number, machine.manufacturer, machine.model,
      centres.find(item => item.id === machine.work_centre_id)?.name));
  const upcoming = groups.week.filter(row => row.status === "outstanding" && maintenanceStatus(row, now) !== "Overdue").length;

  return (
    <div className={styles.page}>
      <header className={styles.header}>
        <div><h1>Maintenance Dashboard</h1><p>Factory-wide planning for visible maintenance checklists · Europe/London</p></div>
        <Link className={styles.primary} href="/maintenance-dashboard/checklists">Browse &amp; search checklist folders</Link>
      </header>
      <label className={styles.filter}>Work centre
        <select value={centre} onChange={event => setCentre(event.target.value)}>
          <option value="">All authorised work centres</option>
          {centres.map(item => <option key={item.id} value={item.id}>{item.name}</option>)}
          <option value="unknown">Unknown / unassigned</option>
        </select>
      </label>
      <section className={styles.card}>
        <h2>Overdue checks {report.data && `(${groups.overdue.length})`}</h2>
        <Notice result={report} />
        {report.data && (groups.overdue.length ? <ul className={styles.list}>{groups.overdue.map(row =>
          <li key={row.id}><strong><CheckLink machine={row.machine_id} template={row.template_id}>{row.template_name}</CheckLink></strong>
            <span>{row.machine_name} · {row.work_centre_name}</span>
            <span>Due {displayTime(row.due_at)} · {daysOverdue(row.due_at, now)} calendar days overdue · {row.started ? "Started" : "Not started"}</span></li>)}</ul> : <p>No recorded overdue checks.</p>)}
      </section>
      <section className={styles.card}>
        <h2>Checks this week</h2>
        <p>Monday–Sunday · {report.data ? `${upcoming} recorded upcoming or due today; ${report.data.projectionsUnavailable ? "planned checks unavailable" : `${projections.length} unconfirmed planned checks`}` : "schedule unavailable"}. Overdue and completed checks are shown for context, not included in upcoming work.</p>
        <Notice result={report} />
        {report.data && <>
          <p className={styles.note}>Planned checks without generated obligations are estimates, not confirmed obligations. Later weekly checks depend on completion and may not yet be generated. Confirm the schedule if the list looks incomplete.</p>
          {report.data.projectionsUnavailable && <p role="alert" className={styles.error}>Schedule estimates could not be loaded. Future checks may be missing; contact an administrator.</p>}
          <div className={styles.days}>{weekDates(now).map(day => {
            const due = groups.week.filter(row => row.nominal_date === day);
            const planned = projections.filter(row => row.nominal_date === day);
            return <div key={day} className={styles.day}>
              <h3>{new Intl.DateTimeFormat("en-GB", { weekday: "long", day: "numeric", month: "short", timeZone: "UTC" }).format(new Date(`${day}T12:00:00Z`))} <small>({due.length + planned.length})</small></h3>
              {due.map(row => <div key={row.id} className={styles.item}>
                <CheckLink machine={row.machine_id} template={row.template_id}>{row.template_name}</CheckLink>
                <span>{row.machine_name} · {row.work_centre_name}</span>
                <span>{displayTime(row.due_at)} · {row.frequency} · {maintenanceStatus(row, now)}</span>
              </div>)}
              {planned.map(row => <div key={row.id} className={styles.item}>
                <CheckLink machine={row.machine_id} template={row.template_id}>{row.template_name}</CheckLink>
                <span>{row.machine_name} · {row.work_centre_name}</span>
                <span>{row.nominal_date} · {row.frequency} · Planned, not generated</span>
              </div>)}
              {!due.length && !planned.length && <span className={styles.muted}>No known checks</span>}
            </div>;
          })}</div>
        </>}
      </section>
      <section className={styles.card}>
        <h2>Outstanding, not overdue {report.data && `(${groups.outstanding.length})`}</h2>
        <Notice result={report} />
        {report.data && (groups.outstanding.length ? <ul className={styles.list}>{groups.outstanding.map(row =>
          <li key={row.id}><strong><CheckLink machine={row.machine_id} template={row.template_id}>{row.template_name}</CheckLink></strong>
            <span>{row.machine_name} · {row.work_centre_name} · {displayTime(row.due_at)} · {maintenanceStatus(row, now)}</span></li>)}</ul> : <p>No recorded outstanding checks outside the overdue list.</p>)}
      </section>
      <section className={styles.card}>
        <h2>Completed today {records.data && `(${completed.length})`}</h2><Notice result={records} />
        {records.data && (completed.length ? <ul className={styles.list}>{completed.map(run =>
          <li key={run.id}><Link href={`/checklists/${run.id}`}>{run.checklist_templates.name}</Link>
            <span>{run.machines?.name ?? "Unknown machine"} · {run.work_centres?.name ?? "Unknown"} · {run.completed_at && displayTime(run.completed_at)}</span></li>)}</ul> : <p>No visible maintenance runs completed today.</p>)}
      </section>
      <section className={styles.card}>
        <h2>Recorded failures {records.data && `(${failures.length})`}</h2>
        <p className={styles.note}>Resolution is not tracked here. Only records visible to your account are shown; failures are interpreted using the current checklist definition.</p>
        <Notice result={records} />
        {records.data && (failures.length ? <ul className={styles.list}>{failures.map((failure, index) =>
          <li key={`${failure.run.id}-${index}`}><Link href={`/checklists/${failure.run.id}`}>{failure.run.checklist_templates.name}</Link>
            <span>{failure.run.machines?.name ?? "Unknown machine"} · {failure.run.work_centres?.name ?? "Unknown"}</span>
            <span>{failure.item}{failure.comment ? ` — ${failure.comment}` : ""} · {displayTime(failure.recorded_at)} · Resolution unknown</span></li>)}</ul> : <p>No visible recorded failures.</p>)}
      </section>
      <section className={styles.card}>
        <h2>Machine search</h2>
        <label>Search by name, serial number or work centre
          <input type="search" value={search} onChange={event => setSearch(event.target.value)} placeholder="Search machines" />
        </label>
        <Notice result={equipment} />
        {equipment.data && search.trim() && (machines.length ? <ul className={styles.list}>{machines.map(machine =>
          <li key={machine.id}><Link href={`/machines/${machine.id}`}>{machine.name}</Link>
            <span>{machine.serial_number || "No serial number"} · {centres.find(item => item.id === machine.work_centre_id)?.name ?? "Unknown"}</span></li>)}</ul> : <p>No matching machines.</p>)}
      </section>
      <p className={styles.muted}>Checklist records and machine search are limited by your account&apos;s existing access. Schedule data requires the existing compliance reporting feature.</p>
    </div>
  );
}
