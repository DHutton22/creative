"use client";

import { useMemo, useState } from "react";
import { AlertTriangle, CalendarDays, CheckCircle2, Clock3, Filter, ClipboardCheck } from "lucide-react";

type Frequency = "Every shift" | "Daily" | "Weekly" | "Monthly" | "Quarterly" | "Biannual" | "Annual";
type DemoObligation = {
  id: string;
  checklist: string;
  machine: string;
  workCentre: string;
  frequency: Frequency;
  period: string;
  due: string;
  completed: string | null;
  runId: string | null;
  assignmentId: string | null;
  shift: string | null;
  resolved: boolean;
  reason?: string;
};

// Fixed sample date/time and mock obligation ledger make the demo reproducible and standalone.
// A single row is one expected occurrence, even when both assignmentId and runId are present.
const today = "2026-12-04";
const mockNow = new Date(`${today}T12:00:00`);
const endOfToday = new Date(`${today}T23:59:59.999`);

const initialObligations: DemoObligation[] = [
  { id: "o1", checklist: "CNC Shift Handover", machine: "MAKA CR 27", workCentre: "CNC", frequency: "Every shift", period: "2026-12-04-shift-1", due: "2026-12-04T08:00:00", completed: "2026-12-04T07:42:00", runId: "run-101", assignmentId: "assign-101", shift: "Day shift", resolved: false },
  { id: "o2", checklist: "CNC Shift Handover", machine: "MAKA CR 27", workCentre: "CNC", frequency: "Every shift", period: "2026-12-04-shift-2", due: "2026-12-04T16:00:00", completed: null, runId: null, assignmentId: null, shift: "Late shift", resolved: false },
  { id: "o3", checklist: "Press Daily Start-up", machine: "Dieffenbacher Press 1", workCentre: "Press", frequency: "Daily", period: "2026-12-04", due: "2026-12-04T09:00:00", completed: null, runId: null, assignmentId: "assign-102", shift: null, resolved: false },
  { id: "o4", checklist: "CNC Weekly Tooling Review", machine: "MAKA CR 27", workCentre: "CNC", frequency: "Weekly", period: "2026-W49", due: "2026-12-03T16:00:00", completed: null, runId: null, assignmentId: null, shift: null, resolved: false },
  { id: "o5", checklist: "RTM Monthly Maintenance", machine: "RTM Cell 1", workCentre: "RTM", frequency: "Monthly", period: "2026-12", due: "2026-12-02T12:00:00", completed: "2026-12-03T10:20:00", runId: "run-103", assignmentId: "assign-103", shift: null, resolved: false },
  { id: "o6", checklist: "Press Weekly Safety Audit", machine: "Dieffenbacher Press 1", workCentre: "Press", frequency: "Weekly", period: "2026-W49", due: "2026-12-04T15:00:00", completed: null, runId: null, assignmentId: null, shift: null, resolved: false },
  { id: "o7", checklist: "CNC Monthly Guard Inspection", machine: "Mazak QTN-200", workCentre: "CNC", frequency: "Monthly", period: "2026-12", due: "2026-12-01T12:00:00", completed: null, runId: null, assignmentId: null, shift: null, resolved: false },
  { id: "o8", checklist: "Press Daily Start-up", machine: "Dieffenbacher Press 1", workCentre: "Press", frequency: "Daily", period: "2026-12-03", due: "2026-12-03T09:00:00", completed: null, runId: null, assignmentId: null, shift: null, resolved: true, reason: "Machine formally out of service · mock record" },
  { id: "o9", checklist: "CNC Weekly Tooling Review", machine: "MAKA PE 90", workCentre: "CNC", frequency: "Weekly", period: "2026-W49", due: "2026-12-01T12:00:00", completed: "2026-12-01T11:00:00", runId: "run-104", assignmentId: null, shift: null, resolved: false },
  { id: "o10", checklist: "RTM Daily Start-up", machine: "RTM Cell 1", workCentre: "RTM", frequency: "Daily", period: "2026-12-04", due: "2026-12-04T11:00:00", completed: null, runId: null, assignmentId: null, shift: null, resolved: false },
  { id: "o11", checklist: "Press Monthly Lockout Review", machine: "Dieffenbacher Press 1", workCentre: "Press", frequency: "Monthly", period: "2026-12", due: "2026-12-04T14:00:00", completed: "2026-12-04T13:30:00", runId: "run-105", assignmentId: "assign-105", shift: null, resolved: false },
  { id: "o12", checklist: "RTM Weekly Quality Review", machine: "RTM Cell 1", workCentre: "RTM", frequency: "Weekly", period: "2026-W49", due: "2026-12-01T12:00:00", completed: "2026-12-01T12:25:00", runId: "run-106", assignmentId: null, shift: null, resolved: false },
  { id: "o13", checklist: "CNC Quarterly Safety Review", machine: "MAKA PE 90", workCentre: "CNC", frequency: "Quarterly", period: "2026-Q4", due: "2026-12-07T12:00:00", completed: null, runId: null, assignmentId: null, shift: null, resolved: false },
  { id: "o14", checklist: "Press Biannual Controls Review", machine: "Dieffenbacher Press 1", workCentre: "Press", frequency: "Biannual", period: "2026-H2", due: "2026-12-15T12:00:00", completed: null, runId: null, assignmentId: null, shift: null, resolved: false },
  { id: "o15", checklist: "RTM Annual Certification Check", machine: "RTM Cell 1", workCentre: "RTM", frequency: "Annual", period: "2026", due: "2026-12-20T12:00:00", completed: null, runId: null, assignmentId: null, shift: null, resolved: false },
  { id: "o16", checklist: "CNC Shift Handover", machine: "MAKA PE 90", workCentre: "CNC", frequency: "Every shift", period: "2026-12-04-shift-2", due: "2026-12-04T16:00:00", completed: null, runId: null, assignmentId: null, shift: "Late shift", resolved: false },
];

const labelStyle: React.CSSProperties = { display: "grid", gap: 5, fontSize: 12, color: "#64748b", fontWeight: 600 };
const selectStyle: React.CSSProperties = { minWidth: 145, padding: "9px 10px", borderRadius: 8, border: "1px solid #cbd5e1", background: "white", color: "#334155" };
const colors = {
  green: { bg: "#dcfce7", text: "#166534", dot: "#16a34a" },
  amber: { bg: "#fef3c7", text: "#92400e", dot: "#d97706" },
  red: { bg: "#fee2e2", text: "#991b1b", dot: "#dc2626" },
  grey: { bg: "#f1f5f9", text: "#475569", dot: "#64748b" },
};

function stateOf(item: DemoObligation) {
  if (item.resolved) return { label: "Resolved / excluded", ...colors.grey };
  if (item.completed) {
    return new Date(item.completed).getTime() <= new Date(item.due).getTime()
      ? { label: "Completed on time", ...colors.green }
      : { label: "Completed late", ...colors.amber };
  }
  if (new Date(item.due).getTime() < mockNow.getTime()) return { label: "Overdue", ...colors.red };
  return { label: "Outstanding", ...colors.amber };
}

function displayDate(value: string) {
  return new Date(value).toLocaleString("en-GB", { day: "numeric", month: "short", hour: "2-digit", minute: "2-digit" });
}

function completedOnTime(item: DemoObligation) {
  return Boolean(item.completed && new Date(item.completed).getTime() <= new Date(item.due).getTime());
}

function localDateKey(value: string | Date) {
  const date = typeof value === "string" ? new Date(value) : value;
  const year = date.getFullYear();
  const month = String(date.getMonth() + 1).padStart(2, "0");
  const day = String(date.getDate()).padStart(2, "0");
  return `${year}-${month}-${day}`;
}

export default function CompliancePreviewPage() {
  const [obligations, setObligations] = useState(initialObligations);
  const [workCentre, setWorkCentre] = useState("All work centres");
  const [machine, setMachine] = useState("All machines");
  const [checklist, setChecklist] = useState("All checklists");
  const [from, setFrom] = useState("2026-12-01");
  const [to, setTo] = useState("2026-12-07");

  const filtered = useMemo(() => obligations.filter((item) => {
    const day = item.due.slice(0, 10);
    return (workCentre === "All work centres" || item.workCentre === workCentre)
      && (machine === "All machines" || item.machine === machine)
      && (checklist === "All checklists" || item.checklist === checklist)
      && day >= from && day <= to;
  }), [obligations, workCentre, machine, checklist, from, to]);

  // One obligation is one expected occurrence. Assignment and run IDs are references on that row,
  // never separate counted records. Excluded/resolved rows remain in the history ledger.
  const dueToday = filtered.filter((item) => item.due.slice(0, 10) === today && !item.resolved);

  // Completed Today is completion-based: it includes checks completed today regardless of whether
  // the obligation was originally due today or was already overdue.
  const completedToday = filtered.filter((item) => item.completed && localDateKey(item.completed) === today);
  const onTimeCompletedToday = completedToday.filter(completedOnTime);
  const lateCompletedToday = completedToday.filter((item) => !completedOnTime(item));

  const onTimeToday = dueToday.filter((item) => item.completed && localDateKey(item.completed) === today && completedOnTime(item));

  const dueLaterToday = filtered.filter((item) =>
    !item.completed &&
    !item.resolved &&
    item.due.slice(0, 10) === today &&
    new Date(item.due).getTime() >= mockNow.getTime()
  );

  const overdue = filtered.filter((item) =>
    !item.completed &&
    !item.resolved &&
    new Date(item.due).getTime() < mockNow.getTime()
  );

  const dailyPct = dueToday.length
    ? Math.round(onTimeToday.length / dueToday.length * 100)
    : 0;

  const weekStart = "2026-11-30";
  const weekExpected = filtered.filter((item) =>
    item.due.slice(0, 10) >= weekStart &&
    item.due.slice(0, 10) <= today &&
    !item.resolved
  );
  const weeklyPct = weekExpected.length
    ? Math.round(weekExpected.filter(completedOnTime).length / weekExpected.length * 100)
    : 0;

  const monthExpected = filtered.filter((item) =>
    item.due.startsWith("2026-12-") &&
    new Date(item.due).getTime() <= endOfToday.getTime() &&
    !item.resolved
  );
  const monthlyPct = monthExpected.length
    ? Math.round(monthExpected.filter(completedOnTime).length / monthExpected.length * 100)
    : 0;

  const upcoming = filtered.filter((item) =>
    new Date(item.due).getTime() > endOfToday.getTime() &&
    !item.completed &&
    !item.resolved
  ).sort((a, b) => a.due.localeCompare(b.due));

  // The chart is derived from the underlying mock obligations. It is not a hard-coded count series.
  const trend = useMemo(() => {
    const chartDates: Date[] = [];
    const start = new Date("2026-12-01T12:00:00");
    for (let index = 0; index < 7; index += 1) {
      const date = new Date(start);
      date.setDate(start.getDate() + index);
      chartDates.push(date);
    }

    return chartDates.map((date) => {
      const dateKey = localDateKey(date);
      const obligationsForDay = filtered.filter((item) =>
        !item.resolved && item.due.slice(0, 10) === dateKey
      );
      const onTime = obligationsForDay.filter(completedOnTime).length;
      const late = obligationsForDay.filter((item) =>
        Boolean(item.completed) && !completedOnTime(item)
      ).length;

      return {
        day: date.toLocaleDateString("en-GB", { weekday: "short" }),
        due: obligationsForDay.length,
        onTime,
        late,
      };
    });
  }, [filtered]);

  const card: React.CSSProperties = { border: "1px solid #e2e8f0", borderRadius: 13, background: "white", padding: 17 };
  const metric = (title: string, value: string | number, color: typeof colors.green, note: string, Icon: typeof Clock3) => (
    <div style={{ ...card, minWidth: 145, flex: 1 }}>
      <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center" }}>
        <span style={{ color: "#64748b", fontSize: 13, fontWeight: 600 }}>{title}</span>
        <span style={{ width: 34, height: 34, borderRadius: 10, background: color.bg, display: "grid", placeItems: "center" }}>
          <Icon size={18} color={color.text} />
        </span>
      </div>
      <div style={{ fontSize: 29, fontWeight: 800, marginTop: 9, color: "#0f172a" }}>{value}</div>
      <div style={{ fontSize: 12, color: "#64748b", marginTop: 4 }}>{note}</div>
    </div>
  );

  const excludeOccurrence = (id: string) => {
    const reason = window.prompt("Record why this expected check is being formally resolved or excluded:")?.trim();
    if (!reason) return;
    setObligations((current) => current.map((item) =>
      item.id === id
        ? { ...item, resolved: true, reason: `Admin demo · ${reason}` }
        : item
    ));
  };

  const table = (items: DemoObligation[], allowResolve = false) => items.length ? items.map((item) => {
    const state = stateOf(item);
    return (
      <div key={item.id} style={{ display: "grid", gridTemplateColumns: "minmax(160px,1.4fr) minmax(110px,1fr) minmax(110px,1fr) minmax(130px,1fr) auto", alignItems: "center", gap: 10, padding: "12px 8px", borderTop: "1px solid #f1f5f9", fontSize: 13 }}>
        <div>
          <strong style={{ color: "#1e293b" }}>{item.checklist}</strong>
          <div style={{ color: "#64748b", marginTop: 3 }}>
            {item.frequency}{item.shift ? ` · ${item.shift}` : ""} · {item.workCentre}
          </div>
        </div>
        <span>{item.machine}</span>
        <span>Due {displayDate(item.due)}</span>
        <span style={{ justifySelf: "start", background: state.bg, color: state.text, padding: "5px 9px", borderRadius: 99, fontSize: 11, fontWeight: 700 }}>{state.label}</span>
        {allowResolve && !item.completed && !item.resolved ? (
          <button
            type="button"
            onClick={() => excludeOccurrence(item.id)}
            style={{ border: "1px solid #cbd5e1", background: "white", padding: "6px 9px", borderRadius: 7, cursor: "pointer", fontSize: 11, color: "#475569" }}
          >
            Resolve / exclude
          </button>
        ) : <span />}
        {item.reason && (
          <small style={{ gridColumn: "1 / -1", color: "#64748b" }}>Recorded reason: {item.reason}</small>
        )}
        {item.assignmentId && item.runId && (
          <small style={{ gridColumn: "1 / -1", color: "#64748b" }}>Assignment and run linked to the same expected check (counted once).</small>
        )}
      </div>
    );
  }) : <p style={{ color: "#64748b", padding: 8 }}>No checks match these filters.</p>;

  const options = (values: string[]) => values.map((value) => <option key={value}>{value}</option>);

  return (
    <main style={{ maxWidth: 1250, margin: "0 auto", color: "#0f172a", paddingBottom: 32 }}>
      <div style={{ display: "flex", justifyContent: "space-between", alignItems: "flex-start", gap: 12, flexWrap: "wrap", marginBottom: 17 }}>
        <div>
          <p style={{ color: "#b45309", fontWeight: 700, fontSize: 12, letterSpacing: ".08em", margin: "0 0 8px" }}>INTERACTIVE PREVIEW · MOCK DATA ONLY</p>
          <h1 style={{ fontSize: 29, margin: 0 }}>Checklist compliance</h1>
          <p style={{ color: "#64748b", margin: "7px 0 0" }}>Compliance is measured against expected scheduled checks, including checks that were never started.</p>
        </div>
        <div style={{ color: "#64748b", fontSize: 12, display: "flex", alignItems: "center", gap: 6 }}>
          <CalendarDays size={16} /> Sample date: 4 Dec 2026
        </div>
      </div>

      <div style={{ ...card, background: "#fffbeb", borderColor: "#fde68a", color: "#854d0e", marginBottom: 16 }}>
        This prototype uses an in-memory sample obligation ledger. Filters, metrics, and resolution actions do not call Supabase or application APIs and reset after reload.
      </div>

      <section style={{ ...card, display: "flex", flexWrap: "wrap", gap: 12, alignItems: "end", marginBottom: 16 }}>
        <div style={{ display: "flex", alignItems: "center", gap: 6, color: "#475569", fontSize: 13, fontWeight: 700, width: "100%" }}>
          <Filter size={16} /> Filters
        </div>
        <label style={labelStyle}>Work centre / business unit
          <select style={selectStyle} value={workCentre} onChange={(event) => setWorkCentre(event.target.value)}>
            {options(["All work centres", "CNC", "Press", "RTM"])}
          </select>
        </label>
        <label style={labelStyle}>Machine
          <select style={selectStyle} value={machine} onChange={(event) => setMachine(event.target.value)}>
            {options(["All machines", ...Array.from(new Set(obligations.map((item) => item.machine)))])}
          </select>
        </label>
        <label style={labelStyle}>Checklist
          <select style={selectStyle} value={checklist} onChange={(event) => setChecklist(event.target.value)}>
            {options(["All checklists", ...Array.from(new Set(obligations.map((item) => item.checklist)))])}
          </select>
        </label>
        <label style={labelStyle}>From
          <input aria-label="Date range start" type="date" value={from} onChange={(event) => setFrom(event.target.value)} style={selectStyle} />
        </label>
        <label style={labelStyle}>To
          <input aria-label="Date range end" type="date" value={to} onChange={(event) => setTo(event.target.value)} style={selectStyle} />
        </label>
        <button
          type="button"
          onClick={() => {
            setWorkCentre("All work centres");
            setMachine("All machines");
            setChecklist("All checklists");
            setFrom("2026-12-01");
            setTo("2026-12-07");
          }}
          style={{ ...selectStyle, cursor: "pointer", fontWeight: 600 }}
        >
          Clear filters
        </button>
      </section>

      <section style={{ display: "flex", gap: 12, flexWrap: "wrap", marginBottom: 16 }}>
        {metric("Checks due today", dueToday.length, colors.amber, "Expected occurrences for today", Clock3)}
        {metric("Completed today", completedToday.length, colors.green, `${onTimeCompletedToday.length} on time · ${lateCompletedToday.length} late`, CheckCircle2)}
        {metric("Due later today", dueLaterToday.length, colors.amber, "Outstanding before end of today", Clock3)}
        {metric("Overdue outstanding", overdue.length, colors.red, "Stays visible until completed or resolved", AlertTriangle)}
        {metric("Daily on-time compliance", `${dailyPct}%`, dailyPct === 100 ? colors.green : colors.amber, `${onTimeToday.length} of ${dueToday.length} due today`, ClipboardCheck)}
        {metric("Weekly on-time compliance", `${weeklyPct}%`, colors.green, "On-time / all expected this week", CalendarDays)}
        {metric("Monthly on-time compliance", `${monthlyPct}%`, colors.green, "On-time / all expected this month", CalendarDays)}
      </section>

      <section style={{ ...card, marginBottom: 16 }}>
        <h2 style={{ margin: "0 0 5px", fontSize: 17 }}>Seven-day completion trend</h2>
        <p style={{ color: "#64748b", fontSize: 12, margin: "0 0 15px" }}>Calculated from filtered mock obligations · green = on time, amber = completed late, pale = expected but uncompleted</p>
        <div style={{ display: "grid", gridTemplateColumns: "repeat(7, minmax(35px, 1fr))", gap: 12, alignItems: "end", height: 155 }}>
          {trend.map((item) => {
            const completed = item.onTime + item.late;
            const outstandingCount = Math.max(0, item.due - completed);
            const barHeight = item.due === 0 ? 14 : Math.max(14, item.due * 15);
            const completionPercent = item.due === 0 ? 0 : completed / item.due * 100;

            return (
              <div key={item.day} style={{ height: "100%", display: "flex", flexDirection: "column", alignItems: "center", justifyContent: "end", gap: 5 }}>
                <div
                  title={`${item.onTime} on time, ${item.late} late, ${outstandingCount} outstanding of ${item.due} due`}
                  style={{ width: "min(42px, 80%)", height: `${barHeight}px`, maxHeight: 115, background: "#e2e8f0", borderRadius: "7px 7px 3px 3px", display: "flex", alignItems: "end", overflow: "hidden" }}
                >
                  {completionPercent > 0 && (
                    <div style={{ height: `${completionPercent}%`, width: "100%", background: "#16a34a", display: "flex", flexDirection: "column", justifyContent: "end", overflow: "hidden" }}>
                      {item.late > 0 && (
                        <div style={{ height: `${item.late / completed * 100}%`, width: "100%", background: "#d97706", flexShrink: 0 }} />
                      )}
                    </div>
                  )}
                </div>
                <span style={{ fontSize: 11, color: "#64748b" }}>{item.day}</span>
              </div>
            );
          })}
        </div>
      </section>

      <section style={{ ...card, marginBottom: 16 }}>
        <h2 style={{ fontSize: 17, margin: "0 0 8px" }}>Checks due later today</h2>
        <div style={{ overflowX: "auto" }}>{table(dueLaterToday)}</div>
      </section>

      <section style={{ ...card, marginBottom: 16 }}>
        <h2 style={{ fontSize: 17, margin: "0 0 8px" }}>Historical overdue checks</h2>
        <p style={{ color: "#64748b", fontSize: 12, margin: "0 0 8px" }}>These remain visible until completion or a formal resolution/exclusion.</p>
        <div style={{ overflowX: "auto" }}>{table(overdue, true)}</div>
      </section>

      <section style={{ ...card, marginBottom: 16 }}>
        <h2 style={{ fontSize: 17, margin: "0 0 8px" }}>Upcoming checks</h2>
        <div style={{ overflowX: "auto" }}>{table(upcoming)}</div>
      </section>

      <section style={card}>
        <h2 style={{ fontSize: 17, margin: "0 0 8px" }}>Expected-check history</h2>
        <p style={{ color: "#64748b", fontSize: 12, margin: "0 0 8px" }}>Includes on-time completions, completed-late checks, unresolved overdue checks, and formally resolved/excluded checks.</p>
        <div style={{ overflowX: "auto" }}>{table(filtered.slice().sort((a, b) => b.due.localeCompare(a.due)))}</div>
      </section>
    </main>
  );
}
