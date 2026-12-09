import { createClient } from "@/lib/supabase/server";
import { NextResponse } from "next/server";

// Development integration candidate. Existing completion behavior is retained
// unless the explicit feature flag is enabled outside production.
const ALLOWED_STATUSES = ["completed", "aborted", "in_progress"] as const;

export async function POST(request: Request) {
  try {
    const supabase = await createClient();
    const { data: { user }, error: authError } = await supabase.auth.getUser();
    if (authError || !user) {
      return NextResponse.json({ error: "Not authenticated" }, { status: 401 });
    }

    const body = await request.json();
    const { runId, status } = body ?? {};
    if (!runId || !status) {
      return NextResponse.json({ error: "runId and status are required" }, { status: 400 });
    }
    if (!ALLOWED_STATUSES.includes(status)) {
      return NextResponse.json({ error: "Invalid status" }, { status: 400 });
    }

    // Never enable before the approved RPC is deployed, signed-session tested,
    // and the checklist-run ownership/role checks are verified in the database.
    const useComplianceRpc =
      process.env.COMPLIANCE_COMPLETION_RPC_ENABLED === "true" &&
      process.env.VERCEL_ENV !== "production";
    if (useComplianceRpc) {
      const { data, error } = await supabase.rpc("complete_checklist_run_with_compliance", {
        p_run_id: runId,
        p_status: status,
      });
      if (error) {
        console.error("[/api/checklist-runs] compliance RPC failed:", error);
        return NextResponse.json({ error: "Checklist completion failed" }, { status: 500 });
      }
      if (!data || typeof data !== "object" || Array.isArray(data) || !("run" in data)) {
        return NextResponse.json({ error: "Unexpected completion response" }, { status: 500 });
      }
      return NextResponse.json(data);
    }

    // Existing working behavior: do not change the operator completion path.
    const updateData: { status: string; completed_at?: string } = { status };
    if (status === "completed" || status === "aborted") {
      updateData.completed_at = new Date().toISOString();
    }
    const { data, error } = await supabase
      .from("checklist_runs")
      .update(updateData)
      .eq("id", runId)
      .select()
      .single();
    if (error) {
      console.error("[/api/checklist-runs] update error:", error);
      return NextResponse.json({ error: error.message }, { status: 500 });
    }
    return NextResponse.json({ run: data });
  } catch (err) {
    console.error("[/api/checklist-runs] exception:", err);
    return NextResponse.json({ error: "Internal error" }, { status: 500 });
  }
}
