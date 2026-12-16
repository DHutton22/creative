import { createClient } from "@/lib/supabase/server";
import { NextResponse } from "next/server";

export async function GET(request: Request) {
  const supabase = await createClient();
  const { data: { user }, error: authError } = await supabase.auth.getUser();
  if (authError || !user) return NextResponse.json({ error: "Not authenticated" }, { status: 401 });

  const params = new URL(request.url).searchParams;
  const runId = params.get("runId");
  const itemId = params.get("itemId");
  if (!runId || !itemId) return NextResponse.json({ error: "runId and itemId are required" }, { status: 400 });
  const { data, error } = await supabase.from("checklist_answers").select("*")
    .eq("run_id", runId).eq("item_id", itemId).maybeSingle();
  if (error) {
    console.error("[/api/checklist-answers] read error:", error);
    return NextResponse.json({ error: "Unable to check the saved answer" }, { status: 500 });
  }
  return NextResponse.json({ answer: data });
}

export async function POST(request: Request) {
  try {
    const supabase = await createClient();
    const { data: { user }, error: authError } = await supabase.auth.getUser();
    if (authError || !user) return NextResponse.json({ error: "Not authenticated" }, { status: 401 });

    let body: unknown;
    try {
      body = await request.json();
    } catch {
      return NextResponse.json({ error: "Invalid JSON body" }, { status: 400 });
    }
    if (!body || typeof body !== "object" || Array.isArray(body)) {
      return NextResponse.json({ error: "Invalid answer" }, { status: 400 });
    }
    const fields = body as Record<string, unknown>;
    const { runId, sectionId, itemId, value, comment, photoUrl, expectedRevision, writeId } = fields;
    if (typeof runId !== "string" || !runId || typeof sectionId !== "string" || !sectionId ||
        typeof itemId !== "string" || !itemId || typeof writeId !== "string" || !writeId ||
        !(expectedRevision === null || typeof expectedRevision === "string") ||
        !(value === null || typeof value === "boolean" || typeof value === "string" ||
          (typeof value === "number" && Number.isFinite(value))) ||
        !(comment === null || typeof comment === "string") ||
        !(photoUrl === null || typeof photoUrl === "string")) {
      return NextResponse.json({ error: "Invalid answer" }, { status: 400 });
    }

    const { data, error } = await supabase.rpc("stage2_save_checklist_answer", {
      p_run_id: runId, p_section_id: sectionId, p_item_id: itemId,
      p_value: value, p_comment: comment, p_photo_url: photoUrl,
      p_expected_revision: expectedRevision, p_write_id: writeId,
    });
    if (error) {
      console.error("[/api/checklist-answers] save error:", error);
      const status = error.code === "40001" ? 409 : error.code === "42501" ? 403 :
        error.code === "23514" ? 409 : error.code === "22P02" || error.code === "22023" ? 400 : 500;
      return NextResponse.json({ error: status === 409 ? "Answer changed or the run is closed" : "Unable to save answer" }, { status });
    }
    if (!data?.stage2_revision) return NextResponse.json({ error: "Save was not confirmed" }, { status: 500 });
    return NextResponse.json({ answer: data });
  } catch (error) {
    console.error("[/api/checklist-answers] exception:", error);
    return NextResponse.json({ error: "Unable to save answer" }, { status: 500 });
  }
}
