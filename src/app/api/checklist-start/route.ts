import { createClient } from "@/lib/supabase/server";
import { NextResponse } from "next/server";

// Existing GET behavior is deliberately unchanged.
export async function GET() {
  try {
    const supabase = await createClient();
    const { data: { user }, error: authError } = await supabase.auth.getUser();
    if (authError || !user) return NextResponse.json({ error: "Not authenticated" }, { status: 401 });
    const [machinesRes, templatesRes] = await Promise.all([
      supabase.from("machines").select("id, name, manufacturer, model").order("name"),
      supabase.from("checklist_templates")
        .select("id, name, type, machine_id, frequency")
        .eq("status", "active").order("name"),
    ]);
    if (machinesRes.error) {
      console.error("[/api/checklist-start] machines error:", machinesRes.error);
      return NextResponse.json({ error: machinesRes.error.message }, { status: 500 });
    }
    if (templatesRes.error) {
      console.error("[/api/checklist-start] templates error:", templatesRes.error);
      return NextResponse.json({ error: templatesRes.error.message }, { status: 500 });
    }
    return NextResponse.json({ machines: machinesRes.data || [], templates: templatesRes.data || [] });
  } catch (err) {
    console.error("[/api/checklist-start] GET exception:", err);
    return NextResponse.json({ error: "Internal error" }, { status: 500 });
  }
}

export async function POST(request: Request) {
  try {
    const supabase = await createClient();
    const { data: { user }, error: authError } = await supabase.auth.getUser();
    if (authError || !user) return NextResponse.json({ error: "Not authenticated" }, { status: 401 });
    const body = await request.json();
    const { templateId, machineId, dueDate, jobNumber } = body ?? {};
    if (!templateId || !machineId) {
      return NextResponse.json({ error: "templateId and machineId are required" }, { status: 400 });
    }

    // Only an approved transaction-backed RPC may associate a run to an
    // obligation. Do not select an obligation in the API and then insert a run
    // separately: that races with other operators and can double-assign.
    // This switch MUST remain unset until the RPC has been deployed and
    // tested with signed sessions, machine checks and concurrent requests.
    const useComplianceStart =
      process.env.COMPLIANCE_START_RPC_ENABLED === "true" &&
      process.env.VERCEL_ENV !== "production";
    if (useComplianceStart) {
      const { data, error } = await supabase.rpc("start_checklist_run_with_compliance", {
        p_template_id: templateId,
        p_machine_id: machineId,
        p_job_number: jobNumber ?? null,
      });
      if (error) {
        console.error("[/api/checklist-start] compliance RPC failed:", error);
        return NextResponse.json({ error: "Unable to start checklist" }, { status: 500 });
      }
      if (!data || typeof data !== "object" || Array.isArray(data) ||
          !("runId" in data) || typeof data.runId !== "string") {
        return NextResponse.json({ error: "Unexpected checklist start response" }, { status: 500 });
      }
      return NextResponse.json({ runId: data.runId });
    }

    // Original working operator path. The existing dueDate field is retained
    // for compatibility, but MUST NOT determine official compliance deadlines.
    const { data, error } = await supabase.from("checklist_runs").insert({
      template_id: templateId,
      machine_id: machineId,
      user_id: user.id,
      status: "in_progress",
      started_at: new Date().toISOString(),
      due_date: dueDate ?? null,
      job_number: jobNumber ?? null,
    }).select("id").single();
    if (error) {
      console.error("[/api/checklist-start] insert error:", error);
      return NextResponse.json({ error: error.message }, { status: 500 });
    }
    return NextResponse.json({ runId: data.id });
  } catch (err) {
    console.error("[/api/checklist-start] POST exception:", err);
    return NextResponse.json({ error: "Internal error" }, { status: 500 });
  }
}
