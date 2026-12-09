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
   ["Required", metrics.required],
  ["Due already", metrics.dueAlready],
  ["Completed on time", metrics.completedOnTime],
  ["Completed late", metrics.completedLate],
  ["Overdue", metrics.overdue],
  ["Scheduled later", metrics.scheduledLater],
  ["Excluded", metrics.excluded],
  ["Resolved", metrics.resolved],
  [
    "On-time compliance (due)",
    metrics.onTimeCompliance === null
      ? "N/A"
      : String(metrics.onTimeCompliance) + "%"
  ],
  [
    "Overall completion (due)",
    metrics.overallCompletion === null
      ? "N/A"
      : String(metrics.overallCompletion) + "%"
  ]
];
  </main>;
}
