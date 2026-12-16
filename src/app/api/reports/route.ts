import { createClient } from "@/lib/supabase/server";
import { NextResponse } from "next/server";

type Relation<T> = T | T[] | null;

function firstRelation<T>(value: Relation<T>): T | null {
  return Array.isArray(value) ? value[0] ?? null : value;
}

interface ReportRun {
  id: string;
  status: string;
  started_at: string;
  completed_at: string | null;
  user_id: string | null;
  machine_id: string | null;
  machines: Relation<{ id: string; name: string }>;
  users: Relation<{
    id: string;
    name: string | null;
    email: string | null;
    role: string | null;
  }>;
  checklist_templates: Relation<{ name: string }>;
}

interface FailedAnswer {
  checklist_runs: Relation<{
    user_id: string | null;
    machine_id: string | null;
    started_at: string;
  }>;
}

interface UserStats {
  id: string;
  name: string;
  email: string;
  role: string;
  completedChecklists: number;
  inProgressChecklists: number;
  failedChecks: number;
  lastActive: string | null;
}

interface MachineStats {
  id: string;
  name: string;
  completedChecklists: number;
  totalRuns: number;
  failedChecks: number;
  compliance: number;
}

export async function GET(request: Request) {
  const supabase = await createClient();
  
  // Get current user
  const { data: { user } } = await supabase.auth.getUser();
  
  if (!user) {
    return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  }

  // Check if user is admin/supervisor
  const { data: userData } = await supabase
    .from("users")
    .select("role")
    .eq("id", user.id)
    .single();

  if (!userData || !["admin", "supervisor", "quality"].includes(userData.role)) {
    return NextResponse.json({ error: "Insufficient permissions" }, { status: 403 });
  }

  const url = new URL(request.url);
  const days = parseInt(url.searchParams.get("days") || "30");
  
  const startDate = new Date();
  startDate.setDate(startDate.getDate() - days);

  // Get all checklist runs
  // Use explicit FK reference because checklist_runs has two FKs to users (user_id and supervisor_id)
  const { data: runs, error: runsError } = await supabase
    .from("checklist_runs")
    .select(`
      id,
      status,
      started_at,
      completed_at,
      user_id,
      machine_id,
      machines (id, name),
      users!checklist_runs_user_id_fkey (id, name, email, role),
      checklist_templates (name)
    `)
    .gte("started_at", startDate.toISOString())
    .order("started_at", { ascending: false });

  if (runsError) {
    console.error("Error fetching runs:", runsError);
    return NextResponse.json({ error: "Failed to fetch data" }, { status: 500 });
  }

  // Get counts
  const totalChecklists = runs?.length || 0;
  const completedChecklists = runs?.filter(r => r.status === "completed").length || 0;
  const inProgress = runs?.filter(r => r.status === "in_progress").length || 0;

  // Get failed checks count
  const { count: failedChecks } = await supabase
    .from("checklist_answers")
    .select("*, checklist_runs!inner(*)", { count: "exact", head: true })
    .eq("value", false)
    .gte("checklist_runs.started_at", startDate.toISOString());

  // Get failed answers per user/machine
  const { data: failedAnswersData } = await supabase
    .from("checklist_answers")
    .select(`
      id,
      checklist_runs!inner (
        user_id,
        machine_id,
        started_at
      )
    `)
    .eq("value", false)
    .gte("checklist_runs.started_at", startDate.toISOString());

  // Aggregate user stats
  const userMap = new Map<string, UserStats>();
  
  (runs || []).forEach((run: ReportRun) => {
    const user = firstRelation(run.users);
    if (!user) return;
    const userId = user.id;
    
    if (!userMap.has(userId)) {
      userMap.set(userId, {
        id: userId,
        name: user.name || "Unknown",
        email: user.email || "",
        role: user.role || "operator",
        completedChecklists: 0,
        inProgressChecklists: 0,
        failedChecks: 0,
        lastActive: null,
      });
    }
    
    const stats = userMap.get(userId);
    if (!stats) return;
    if (run.status === "completed") {
      stats.completedChecklists++;
    } else if (run.status === "in_progress") {
      stats.inProgressChecklists++;
    }
    
    const runTime = run.completed_at || run.started_at;
    if (!stats.lastActive || new Date(runTime) > new Date(stats.lastActive)) {
      stats.lastActive = runTime;
    }
  });

  // Add failed checks to users
  (failedAnswersData || []).forEach((answer: FailedAnswer) => {
    const userId = firstRelation(answer.checklist_runs)?.user_id;
    if (userId && userMap.has(userId)) {
      const stats = userMap.get(userId);
      if (stats) stats.failedChecks++;
    }
  });

  const userStats = Array.from(userMap.values()).sort(
    (a, b) => b.completedChecklists - a.completedChecklists
  );

  // Aggregate machine stats
  const machineMap = new Map<string, MachineStats>();
  
  (runs || []).forEach((run: ReportRun) => {
    const machine = firstRelation(run.machines);
    if (!machine) return;
    const machineId = machine.id;
    
    if (!machineMap.has(machineId)) {
      machineMap.set(machineId, {
        id: machineId,
        name: machine.name,
        completedChecklists: 0,
        totalRuns: 0,
        failedChecks: 0,
        compliance: 100,
      });
    }
    
    const stats = machineMap.get(machineId);
    if (!stats) return;
    stats.totalRuns++;
    if (run.status === "completed") {
      stats.completedChecklists++;
    }
  });

  // Add failed checks to machines
  (failedAnswersData || []).forEach((answer: FailedAnswer) => {
    const machineId = firstRelation(answer.checklist_runs)?.machine_id;
    if (machineId && machineMap.has(machineId)) {
      const stats = machineMap.get(machineId);
      if (stats) stats.failedChecks++;
    }
  });

  // Calculate compliance
  machineMap.forEach((stats) => {
    stats.compliance = stats.totalRuns > 0 
      ? Math.round((stats.completedChecklists / stats.totalRuns) * 100)
      : 100;
  });

  const machineStats = Array.from(machineMap.values()).sort(
    (a, b) => b.completedChecklists - a.completedChecklists
  );

  // Build recent activity
  const recentActivity = (runs || []).slice(0, 20).map((run: ReportRun) => {
    const user = firstRelation(run.users);
    const machine = firstRelation(run.machines);
    const template = firstRelation(run.checklist_templates);
    return {
      id: run.id,
      type: run.status === "completed" ? "checklist_completed" :
            run.status === "aborted" ? "checklist_aborted" : "checklist_started",
      userId: user?.id || "",
      userName: user?.name || "Unknown",
      machineName: machine?.name || "Unknown",
      templateName: template?.name || "Unknown",
      time: run.completed_at || run.started_at,
    };
  });

  // Monthly data
  const monthlyData = [];
  for (let i = 5; i >= 0; i--) {
    const monthStart = new Date();
    monthStart.setMonth(monthStart.getMonth() - i);
    monthStart.setDate(1);
    monthStart.setHours(0, 0, 0, 0);
    
    const monthEnd = new Date(monthStart);
    monthEnd.setMonth(monthEnd.getMonth() + 1);

    const { count: monthTotal } = await supabase
      .from("checklist_runs")
      .select("*", { count: "exact", head: true })
      .gte("started_at", monthStart.toISOString())
      .lt("started_at", monthEnd.toISOString());

    const { count: monthCompleted } = await supabase
      .from("checklist_runs")
      .select("*", { count: "exact", head: true })
      .eq("status", "completed")
      .gte("started_at", monthStart.toISOString())
      .lt("started_at", monthEnd.toISOString());

    const total = monthTotal || 0;
    const completed = monthCompleted || 0;
    
    monthlyData.push({
      month: monthStart.toLocaleString("default", { month: "short" }),
      total,
      completed,
      rate: total > 0 ? Math.round((completed / total) * 100) : 0,
    });
  }

  return NextResponse.json({
    stats: {
      totalChecklists,
      completedChecklists,
      failedChecks: failedChecks || 0,
      inProgress,
      activeUsers: userMap.size,
    },
    userStats,
    machineStats,
    recentActivity,
    monthlyData,
  });
}







