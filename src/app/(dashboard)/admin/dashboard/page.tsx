import { redirect } from "next/navigation";
import { createClient } from "@/lib/supabase/server";
import { ManagementDashboard } from "@/components/ManagementDashboard";

export default async function AdminDashboardPage() {
  const supabase = await createClient();
  const { data: { user }, error } = await supabase.auth.getUser();
  if (error || !user) redirect("/login?redirectTo=%2Fadmin%2Fdashboard");

  const { data: profile, error: profileError } = await supabase
    .from("users").select("role").eq("id", user.id).single();
  if (profileError) console.error("[AdminDashboard] Unable to verify role:", profileError);
  if (profileError || !profile || !["admin", "supervisor"].includes(profile.role)) {
    redirect("/work-centres");
  }

  return <ManagementDashboard />;
}
