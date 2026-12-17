import { createClient } from "@/lib/supabase/server";
import { NextRequest, NextResponse } from "next/server";

type RunStatusRow = {
  id: string;
  template_id: string;
  machine_id: string;
  work_centre_id: string | null;
  status: string;
  started_at: string;
  completed_at: string | null;
  due_date: string | null;
  checklist_templates: { name: string; frequency: string | null };
  machines: { id: string; name: string } | null;
  work_centres: { name: string } | null;
  users: { name: string } | null;
};

export async function GET(request: NextRequest) {
  try {
    const supabase = await createClient();
    const { searchParams } = new URL(request.url);
    const includeActivity = searchParams.get("activity") === "true";

    // Get current user
    const {
      data: { user },
      error: authError,
    } = await supabase.auth.getUser();

    if (authError || !user) {
      return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
    }
    const { data: profile, error: roleError } = await supabase
      .from("users").select("role").eq("id", user.id).single();
    if (roleError || !profile || !["admin", "supervisor"].includes(profile.role)) {
      return NextResponse.json({ error: "Forbidden" }, { status: 403 });
    }

    // Fetch visible runs with user info.
    // Use explicit foreign key reference because checklist_runs has two FKs to users (user_id and supervisor_id)
    const checklists: RunStatusRow[] = [];
    const pageSize = 500;
    for (let offset = 0; ; offset += pageSize) {
      const { data: page, error } = await supabase
        .from("checklist_runs")
        .select(
          `
        id,
        template_id,
        machine_id,
        work_centre_id,
        user_id,
        status,
        started_at,
        completed_at,
        due_date,
        checklist_templates!inner (
          name,
          frequency
        ),
        machines (
          id,
          name
        ),
        work_centres (name),
        users!checklist_runs_user_id_fkey (
          name
        )
        `
        )
        .in("status", ["in_progress", "completed", "aborted", "blocked_critical"])
        .order("started_at", { ascending: false })
        .order("id", { ascending: false })
        .range(offset, offset + pageSize - 1)
        .overrideTypes<RunStatusRow[], { merge: false }>();

      if (error) {
        console.error("Error fetching checklists:", error);
        return NextResponse.json({ error: error.message }, { status: 500 });
      }
      checklists.push(...page);
      if (checklists.length > 50000) {
        return NextResponse.json({ error: "Too many runs to display. Use the date-bounded compliance report." }, { status: 503 });
      }
      if (page.length < pageSize) break;
    }

    // Calculate compliance status for each checklist
    const now = new Date();
    const checklistsWithStatus = checklists.map((checklist) => {
      const frequency = checklist.checklist_templates?.frequency || 'once';
      const isScheduled = frequency !== 'once' && checklist.due_date !== null;
      
      let compliance_status: string = checklist.status === "in_progress" ? "in_progress" : checklist.status;
      let days_overdue = 0;

      if (checklist.status === "completed") {
        compliance_status = "completed";
      } else if (checklist.status === "in_progress" && isScheduled && checklist.due_date) {
        // Only scheduled checklists get traffic light treatment
        const dueDate = new Date(checklist.due_date);
        const diffTime = dueDate.getTime() - now.getTime();
        const diffDays = Math.ceil(diffTime / (1000 * 60 * 60 * 24));

        if (diffTime < 0) {
          compliance_status = "overdue";
          days_overdue = Math.ceil(-diffTime / (1000 * 60 * 60 * 24));
        } else if (diffDays <= 3) {
          compliance_status = "due_soon";
        } else {
          compliance_status = "on_time";
        }
      }
      // Ad-hoc checklists stay as "in_progress" - no pressure, just recording

      return {
        id: checklist.id,
        template_id: checklist.template_id,
        machine_id: checklist.machine_id,
        template_name: checklist.checklist_templates?.name || "Unknown",
        machine_name: checklist.machines?.name || null,
        work_centre_id: checklist.work_centre_id,
        work_centre_name: checklist.work_centres?.name || "Unknown",
        user_name: checklist.users?.name || null,
        frequency: frequency,
        status: checklist.status,
        due_date: checklist.due_date,
        started_at: checklist.started_at,
        completed_at: checklist.completed_at,
        compliance_status,
        days_overdue,
        is_scheduled: isScheduled,
      };
    });

    // Optionally fetch activity log
    let activity: any[] = [];
    if (includeActivity) {
      try {
        // Note: activity_log table may not exist yet if SQL migration hasn't been run
        const { data: activityData, error: activityError } = await supabase
          .from("activity_log")
          .select(`
            id,
            action_type,
            entity_type,
            entity_id,
            machine_id,
            metadata,
            created_at,
            users!activity_log_user_id_fkey (name),
            machines (name)
          `)
          .order("created_at", { ascending: false })
          .limit(20);

        if (!activityError && activityData) {
          activity = activityData.map((item: any) => ({
            id: item.id,
            action_type: item.action_type,
            user_name: item.users?.name || "Unknown",
            machine_name: item.machines?.name || null,
            created_at: item.created_at,
            metadata: item.metadata,
          }));
        }
      } catch (e) {
        // Activity log table may not exist yet - that's OK
        console.log("Activity log not available (run command-center-tables.sql migration)");
      }
    }

    return NextResponse.json({ 
      checklists: checklistsWithStatus,
      ...(includeActivity && { activity }),
    });
  } catch (error) {
    console.error("Error in checklist status API:", error);
    return NextResponse.json(
      { error: "Internal server error" },
      { status: 500 }
    );
  }
}
