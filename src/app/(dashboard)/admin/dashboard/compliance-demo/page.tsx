"use client";

import { useMemo, useState } from "react";

// DEVELOPMENT DEMONSTRATION ONLY. All rows below are synthetic and local to this page.
// No Supabase client, network requests, mutations, or production data.
type Status = "completed_on_time" | "completed_late" | "outstanding" | "excluded" | "resolved";
type Frequency = "Every shift" | "Daily" | "Weekly" | "Monthly" | "Quarterly" | "Biannual" | "Annual";
type Obligation = {
  id: string;
  template: string;
  machine: string;
  workCentre: string;
  frequency: Frequency;
  dueAt: string;
  completedAt: string | null;
  status: Status;
  reason?: string;
};

// Deliberately synthetic dates relative to a fixed demonstration instant, so the demo
// is reproducible and avoids server/client hydration differences.
const HOUR = 60 * 60 * 1000;
function makeDemoRows(now: Date): Obligation[] {
  const due = (hours: number) => new Date(now.getTime() + hours * HOUR).toISOString();
  return [
    { id: "D-001", template: "Press start-up inspection", machine: "Press 1", workCentre: "Press", frequency: "Every shift", dueAt: due(-28), completedAt: due(-29), status: "completed_on_time" },
    { id: "D-002", template: "Press start-up inspection", machine: "Press 2", workCentre: "Press", frequency: "Every shift", dueAt: due(-20), completedAt: due(-18), status: "completed_late" },
    { id: "D-003", template: "Press daily safety check", machine: "Press 1", workCentre: "Press", frequency: "Daily", dueAt: due(-6), completedAt: null, status: "outstanding" },
    { id: "D-004", template: "CNC daily inspection", machine: "CNC 1", workCentre: "CNC", frequency: "Daily", dueAt: due(4), completedAt: null, status: "outstanding" },
    { id: "D-005", template: "CNC weekly checks", machine: "CNC 2", workCentre: "CNC", frequency: "Weekly", dueAt: due(-72), completedAt: due(-71), status: "completed_late" },
    { id: "D-006", template: "Bonding equipment inspection", machine: "Bonding Cell 1", workCentre: "Bonding", frequency: "Monthly", dueAt: due(-48), completedAt: null, status: "outstanding" },
    { id: "D-007", template: "Paint booth check", machine: "Paint Booth 1", workCentre: "Paint", frequency: "Daily", dueAt: due(-3), completedAt: null, status: "excluded", reason: "Approved equipment downtime (synthetic)" },
    { id: "D-008", template: "Press statutory inspection", machine: "Press 2", workCentre: "Press", frequency: "Annual", dueAt: due(-24), completedAt: null, status: "resolved", reason: "Authorised resolution, not completion (synthetic)" },
    { id: "D-009", template: "CNC quarterly inspection", machine: "CNC 1", workCentre: "CNC", frequency: "Quarterly", dueAt: due(120), completedAt: null, status: "outstanding" },
    { id: "D-010", template: "Bonding biannual check", machine: "Bonding Cell 1", workCentre: "Bonding", frequency: "Biannual", dueAt: due(-168), completedAt: due(-169), status: "completed_on_time" },
    { id: "D-011", template: "Press daily safety check", machine: "Press 2", workCentre: "Press", frequency: "Daily", dueAt: due(-1), completedAt: due(-2), status: "completed_on_time" },
    { id: "D-012", template: "Paint booth weekly check", machine: "Paint Booth 1", workCentre: "Paint", frequency: "Weekly", dueAt: due(26), completedAt: null, status: "outstanding" },
  ];
}
function classify(row: Obligation, now: Date): string {
  if (row.status === "excluded") return "Excluded";
  if (row.status === "resolved") return "Resolved, not completed";
  if (row.status === "completed_on_time") return "Completed on time";
  if (row.status === "completed_late") return "Completed late";
  return new Date(row.dueAt).getTime() <= now.getTime() ? "Overdue" : "Outstanding";
}
const panel: React.CSSProperties = { background: "#fff", border: "1px solid #dbe3ee", borderRadius: 12, padding: 18 };
const control: React.CSSProperties = { border: "1px solid #cbd5e1", borderRadius: 8, padding: "9px 12px", background: "white", color: "#0f172a", minWidth: 150 };
const heading: React.CSSProperties = { fontSize: 12, color: "#64748b", fontWeight: 700, textTransform: "uppercase", letterSpacing: ".05em" };
const statusColor: Record<string, string> = { "Completed on time": "#166534", "Completed late": "#92400e", "Outstanding": "#1d4ed8", "Overdue": "#b91c1c", "Excluded": "#64748b", "Resolved, not completed": "#7c3aed" };

export default function ComplianceDemoPage() {
  // Fixed demonstration instant, avoiding server/client hydration differences.
  const [referenceTime] = useState(() => new Date("2026-12-08T12:00:00.000Z"));
  const [rows] = useState(() => makeDemoRows(referenceTime));
  const [centre, setCentre] = useState("All");
  const [machine, setMachine] = useState("All");
  const [status, setStatus] = useState("All");
  const [period, setPeriod] = useState("All");
  const centres = ["All", ...Array.from(new Set(rows.map(r => r.workCentre)))];
  const machines = ["All", ...Array.from(new Set(rows.filter(r => centre === "All" || r.workCentre === centre).map(r => r.machine)))];
  const filtered = useMemo(() => rows.filter(r => {
    const delta = new Date(r.dueAt).getTime() - referenceTime.getTime();
    return (centre === "All" || r.workCentre === centre)
      && (machine === "All" || r.machine === machine)
      && (status === "All" || classify(r, referenceTime) === status)
      && (period === "All" || (period === "Past due" && delta <= 0) || (period === "Next 7 days" && delta > 0 && delta <= 7 * 24 * HOUR));
  }), [rows, centre, machine, status, period, referenceTime]);
  const counts = filtered.reduce((acc, r) => { const label = classify(r, referenceTime); acc[label] = (acc[label] || 0) + 1; return acc; }, {} as Record<string, number>);
  const excluded = counts.Excluded || 0;
  const required = filtered.length - excluded;
  const onTime = counts["Completed on time"] || 0;
  const late = counts["Completed late"] || 0;
  const completed = onTime + late;
  const dueSoFar = filtered.filter(r => r.status !== "excluded" && new Date(r.dueAt) <= referenceTime).length;
  const pct = (value: number, total: number) => total ? `${Math.round(value / total * 100)}%` : "N/A";
  const cards = [
    ["Required obligations", String(required)],
    ["Completed on time", String(onTime)],
    ["Completed late", String(late)],
    ["Overdue", String(counts.Overdue || 0)],
    ["Outstanding", String(counts.Outstanding || 0)],
    ["Excluded", String(excluded)],
    ["On-time compliance", pct(onTime, required)],
    ["Overall completion", pct(completed, required)],
  ];
  return <main style={{ maxWidth: 1240, margin: "0 auto", padding: "16px 0 40px", color: "#0f172a" }}>
    <div style={{ ...panel, background: "#fff7ed", borderColor: "#fdba74", marginBottom: 20 }} role="status">
      <strong>DEVELOPMENT DEMONSTRATION • SYNTHETIC DATA ONLY</strong><div style={{ fontSize: 13, marginTop: 5 }}>This page is not connected to Supabase. Figures are illustrative and must not be used to assess factory compliance. No records can be changed here.</div>
    </div>
    <h1 style={{ fontSize: 29, margin: "0 0 6px" }}>Checklist Compliance</h1>
    <p style={{ color: "#64748b", margin: "0 0 20px" }}>Expected checks, completions and missed obligations. Counts are per required occurrence, not per run.</p>
    <section style={{ ...panel, marginBottom: 16 }} aria-label="Dashboard filters">
      <div style={{ display: "flex", gap: 12, flexWrap: "wrap" }}>
        <label><div style={heading}>Work centre</div><select style={control} value={centre} onChange={e => { setCentre(e.target.value); setMachine("All"); }}>{centres.map(x => <option key={x}>{x}</option>)}</select></label>
        <label><div style={heading}>Machine</div><select style={control} value={machine} onChange={e => setMachine(e.target.value)}>{machines.map(x => <option key={x}>{x}</option>)}</select></label>
        <label><div style={heading}>Status</div><select style={control} value={status} onChange={e => setStatus(e.target.value)}>{["All", "Completed on time", "Completed late", "Outstanding", "Overdue", "Excluded", "Resolved, not completed"].map(x => <option key={x}>{x}</option>)}</select></label>
        <label><div style={heading}>Due period</div><select style={control} value={period} onChange={e => setPeriod(e.target.value)}>{["All", "Past due", "Next 7 days"].map(x => <option key={x}>{x}</option>)}</select></label>
      </div>
    </section>
    <section aria-label="Compliance metrics" style={{ display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(190px, 1fr))", gap: 12, marginBottom: 16 }}>
      {cards.map(([label, value]) => <div key={label} style={panel}><div style={heading}>{label}</div><div style={{ fontSize: 28, fontWeight: 800, marginTop: 9 }}>{value}</div></div>)}
    </section>
    <div style={{ ...panel, background: "#eff6ff", marginBottom: 16, color: "#1e40af" }}>
      <strong>Due already:</strong> {dueSoFar} &nbsp; <strong>Scheduled later:</strong> {required - dueSoFar} &nbsp; <strong>Resolved without completion:</strong> {counts["Resolved, not completed"] || 0}
      <div style={{ fontSize: 12, marginTop: 5 }}>Headline percentages use all required obligations in the selected filter, including future obligations. Due-to-date reporting should use the due-already subset.</div>
    </div>
    <section style={panel}>
      <h2 style={{ fontSize: 19, margin: "0 0 12px" }}>Required checklist occurrences ({filtered.length})</h2>
      <div style={{ overflowX: "auto" }}><table style={{ width: "100%", borderCollapse: "collapse", textAlign: "left", fontSize: 13 }}>
        <thead><tr>{["Checklist", "Machine", "Work centre", "Frequency", "Due (London)", "Status"].map(h => <th key={h} style={{ padding: 10, borderBottom: "2px solid #e2e8f0", whiteSpace: "nowrap" }}>{h}</th>)}</tr></thead>
        <tbody>{filtered.map(r => { const label = classify(r, referenceTime); return <tr key={r.id}>
          <td style={{ padding: 10, borderBottom: "1px solid #e2e8f0", fontWeight: 600 }}>{r.template}</td>
          <td style={{ padding: 10, borderBottom: "1px solid #e2e8f0" }}>{r.machine}</td>
          <td style={{ padding: 10, borderBottom: "1px solid #e2e8f0" }}>{r.workCentre}</td>
          <td style={{ padding: 10, borderBottom: "1px solid #e2e8f0" }}>{r.frequency}</td>
          <td style={{ padding: 10, borderBottom: "1px solid #e2e8f0", whiteSpace: "nowrap" }}>{new Intl.DateTimeFormat("en-GB", { timeZone: "Europe/London", dateStyle: "medium", timeStyle: "short" }).format(new Date(r.dueAt))}</td>
          <td style={{ padding: 10, borderBottom: "1px solid #e2e8f0", color: statusColor[label], fontWeight: 700 }}>{label}{r.reason ? <div style={{ color: "#64748b", fontSize: 11, fontWeight: 400 }}>{r.reason}</div> : null}</td>
        </tr>; })}</tbody>
      </table></div>
      {filtered.length === 0 && <p>No obligations match these filters.</p>}
    </section>
  </main>;
}
