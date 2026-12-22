import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";
import { isFailed, type AnswerValue, type FailureItem } from "@/lib/checklist/failure";
import { londonDate } from "@/lib/checklist-compliance/advanced-dashboard";

type Item = FailureItem & { id: string; label?: string; question?: string };
type Run = {
  id: string;
  work_centre_id: string | null;
  completed_at: string | null;
  checklist_templates: { name: string; json_definition: { sections?: { items?: Item[] }[] } | null };
  machines: { name: string } | null;
  work_centres: { name: string } | null;
};
type Answer = { item_id: string; value: AnswerValue; comment: string | null; answered_at: string; checklist_runs: Run };

export async function GET() {
  const db = await createClient();
  const { data: { user }, error: authError } = await db.auth.getUser();
  if (authError || !user) return NextResponse.json({ error: "Not authenticated" }, { status: 401 });
  const { data: profile, error: roleError } = await db.from("users").select("role").eq("id", user.id).single();
  if (roleError || !["admin", "supervisor", "quality", "maintenance"].includes(profile?.role)) {
    return NextResponse.json({ error: "Forbidden" }, { status: 403 });
  }

  try {
    const now = new Date();
    const today = londonDate(now);
    const after = new Date(now.getTime() - 48 * 60 * 60 * 1000).toISOString();
    const completed: Run[] = [];
    const answers: Answer[] = [];
    const pageSize = 500;
    for (let offset = 0; ; offset += pageSize) {
      const { data, error } = await db.from("checklist_runs")
        .select("id,work_centre_id,completed_at,checklist_templates!inner(name,type,json_definition),machines(name),work_centres(name)")
        .eq("status", "completed").eq("checklist_templates.type", "maintenance").gte("completed_at", after)
        .order("id").range(offset, offset + pageSize - 1).overrideTypes<Run[], { merge: false }>();
      if (error) throw error;
      completed.push(...data.filter(run => run.completed_at && londonDate(new Date(run.completed_at)) === today));
      if (data.length < pageSize) break;
      if (offset >= 49500) throw new Error("Too many completed runs");
    }
    for (let offset = 0; ; offset += pageSize) {
      const { data, error } = await db.from("checklist_answers")
        .select("item_id,value,comment,answered_at,checklist_runs!inner(id,work_centre_id,completed_at,checklist_templates!inner(name,type,json_definition),machines(name),work_centres(name))")
        .eq("checklist_runs.checklist_templates.type", "maintenance")
        .order("id").range(offset, offset + pageSize - 1).overrideTypes<Answer[], { merge: false }>();
      if (error) throw error;
      answers.push(...data);
      if (data.length < pageSize) break;
      if (offset >= 49500) throw new Error("Too many answers");
    }
    const failures = answers.flatMap(answer => {
      const item = answer.checklist_runs.checklist_templates.json_definition?.sections
        ?.flatMap(section => section.items ?? []).find(candidate => candidate.id === answer.item_id);
      if (!item || !isFailed(item, answer.value)) return [];
      return [{ run: answer.checklist_runs, item: item.label || item.question || answer.item_id,
        comment: answer.comment, recorded_at: answer.answered_at }];
    }).sort((a, b) => b.recorded_at.localeCompare(a.recorded_at));
    return NextResponse.json({ completed, failures }, { headers: { "Cache-Control": "no-store" } });
  } catch (error) {
    console.error("Unable to load maintenance checklist records:", error);
    return NextResponse.json({ error: "Unable to load checklist records. Contact an administrator." }, { status: 500 });
  }
}
