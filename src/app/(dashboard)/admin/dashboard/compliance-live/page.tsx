"use client";

import { useCallback, useEffect, useMemo, useState } from "react";
import { mapDashboardRows, summarizeDashboard, type ApiObligation, type DashboardRow } from "@/lib/checklist-compliance/dashboard-records";

type ViewState = "loading" | "ready" | "unavailable" | "unauthorised" | "error";
const statusLabels: Record<DashboardRow["status"], string> = {
  outstanding: "Outstanding", completed_on_time: "Completed on time", completed_late: "Completed late",
  excluded: "Excluded", resolved: "Resolved, not completed",
};
const box: React.CSSProperties = { padding: 18, borderRadius: 12, border: "1px solid #dbe3ee", background: "#fff" };
const control: React.CSSProperties = { padding: "9px 12px", border: "1px solid #cbd5e1", borderRadius: 8, minWidth: 150 };
export default function ComplianceLivePage() {
  const [rows, setRows] = useState<DashboardRow[]>([]);
  const [state, setState] = useState<ViewState>("loading");
  const [centre, setCentre] = useState("All");
  const [machine, setMachine] = useState("All");
  const [status, setStatus] = useState("All");
  const [lastLoaded, setLastLoaded] = useState<string | null>(null);
  const load = useCallback(async () => {
    setState("loading");
    try {
      const response = await fetch("/api/admin/compliance-obligations", { cache: "no-store", credentials: "same-origin" });
      if (response.status === 401 || response.status === 403) { setState("unauthorised"); return; }
      if (response.status === 503) { setState("unavailable"); return; }
      if (!response.ok) { setState("error"); return; }
      const payload: unknown = await response.json();
      if (!payload || typeof payload !== "object" || !("rows" in payload) || !Array.isArray(payload.rows)) {
        setState("error"); return;
      }
      setRows(mapDashboardRows(payload.rows as ApiObligation[]));
      setLastLoaded(new Date().toISOString());
      setState("ready");
    } catch { setState("error"); }
  }, []);
  useEffect(() => { void load(); }, [load]);
  const centres = ["All", ...Array.from(new Set(rows.map(x => x.workCentre))).sort()];
  const machines = ["All", ...Array.from(new Set(rows.filter(x => centre === "All" || x.workCentre === centre).map(x => x.machine))).sort()];
  const filtered = useMemo(() => rows.filter(x =>
    (centre === "All" || x.workCentre === centre) &&
    (machine === "All" || x.machine === machine) &&
    (status === "All" || x.status === status)
  ), [rows, centre, machine, status]);
  const metrics = summarizeDashboard(filtered, new Date());
  const cards = [
    ["Required", metrics.required], ["Due already", metrics.dueAlready],
    ["Completed on time", metrics.completedOnTime], ["Completed late", metrics.completedLate],
    ["Overdue", metrics.overdue], ["Scheduled later", metrics.scheduledLater],
    ["Excluded", metrics.excluded], ["Resolved", metrics.resolved],
    ["On-time compliance (due)", metrics.onTimeCompliance === null ? "N/A" : `${metrics.onTimeCompliance}%`],
    ["Overall completion (due)", metrics.overallCompletion === null ? "N/A" : `${metrics.overallCompletion}%`],
  ];
  return <main style={{ maxWidth: 1260, margin: "0 auto", padding: "24px 12px", color: "#0f172a" }}>
    <h1 style={{ fontSize: 28, marginBottom: 8 }}>Checklist Compliance</h1>
    <p style={{ color: "#64748b", marginTop: 0 }}>Authenticated, read-only obligation reporting. Required checks are counted even when no checklist run exists.</p>
    <div style={{ ...box, background: "#eff6ff", marginBottom: 18 }}>
      <strong>Database-backed development view</strong>
      <div style={{ fontSize: 13, marginTop: 6 }}>This page never substitutes mock figures when data is unavailable. No checklist or compliance records can be changed here.</div>
    </div>
    {state !== "ready" ? <section style={box} role="status">
      <strong>{state === "loading" ? "Loading compliance data..." : state === "unavailable" ? "Compliance database connection not enabled" : state === "unauthorised" ? "You are not authorised to view compliance data" : "Unable to load compliance data"}</strong>
      <p>{state === "unavailable" ? "The protected API is intentionally disabled until the approved database migration, permissions and completion linking are ready. The existing synthetic preview remains separate." : state === "error" ? "Check the development API and server logs. No compliance figures are shown because the data could not be verified." : state === "unauthorised" ? "Sign in with an authorised account. Access cannot be bypassed through this page." : ""}</p>
      <button type="button" style={control} onClick={() => void load()}>Retry</button>
    </section> : <>
      <div style={{ display: "flex", gap: 12, flexWrap: "wrap", alignItems: "end", marginBottom: 18 }}>
        <label>Work centre<br/><select style={control} value={centre} onChange={e => { setCentre(e.target.value); setMachine("All"); }}>{centres.map(x => <option key={x} value={x}>{x}</option>)}</select></label>
        <label>Machine<br/><select style={control} value={machine} onChange={e => setMachine(e.target.value)}>{machines.map(x => <option key={x} value={x}>{x}</option>)}</select></label>
        <label>Status<br/><select style={control} value={status} onChange={e => setStatus(e.target.value)}><option value="All">All</option>{Object.entries(statusLabels).map(([key,label]) => <option key={key} value={key}>{label}</option>)}</select></label>
        <button type="button" style={control} onClick={() => void load()}>Refresh</button>
      </div>
      <section style={{ display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(180px, 1fr))", gap: 12, marginBottom: 18 }} aria-label="Compliance figures">
        {cards.map(([label,value]) => <div style={box} key={label}><div style={{ fontSize: 12, color: "#64748b" }}>{label}</div><div style={{ fontSize: 27, fontWeight: 750 }}>{value}</div></div>)}
      </section>
      <section style={box}>
        <h2 style={{ marginTop: 0 }}>Required checklist occurrences ({filtered.length})</h2>
        <div style={{ overflowX: "auto" }}><table style={{ width: "100%", borderCollapse: "collapse", textAlign: "left", fontSize: 13 }}>
          <thead><tr>{["Checklist", "Machine", "Work centre", "Frequency", "Due (London)", "Status"].map(h => <th key={h} style={{ padding: 10, borderBottom: "2px solid #e2e8f0" }}>{h}</th>)}</tr></thead>
          <tbody>{filtered.map(r => <tr key={r.id}>
            <td style={{ padding: 10, borderBottom: "1px solid #e2e8f0" }}>{r.checklist}</td>
            <td style={{ padding: 10, borderBottom: "1px solid #e2e8f0" }}>{r.machine}</td>
            <td style={{ padding: 10, borderBottom: "1px solid #e2e8f0" }}>{r.workCentre}</td>
            <td style={{ padding: 10, borderBottom: "1px solid #e2e8f0" }}>{r.frequency}</td>
            <td style={{ padding: 10, borderBottom: "1px solid #e2e8f0", whiteSpace: "nowrap" }}>{new Intl.DateTimeFormat("en-GB", { timeZone: "Europe/London", dateStyle: "medium", timeStyle: "short" }).format(new Date(r.due))}</td>
            <td style={{ padding: 10, borderBottom: "1px solid #e2e8f0" }}>{statusLabels[r.status]}</td>
          </tr>)}</tbody>
        </table></div>
        {filtered.length === 0 && <p>No matching obligations.</p>}
        {lastLoaded && <p style={{ fontSize: 12, color: "#64748b" }}>Last loaded: {new Intl.DateTimeFormat("en-GB", { timeZone: "Europe/London", dateStyle: "medium", timeStyle: "short" }).format(new Date(lastLoaded))}. The API currently limits responses to 500 rows; totals are for returned rows only.</p>}
      </section>
    </>}
  </main>;
}
