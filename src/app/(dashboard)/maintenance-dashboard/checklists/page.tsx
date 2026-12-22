"use client";

import { useRouter } from "next/navigation";
import { ChecklistStart } from "@/components/checklist-start";

export default function MaintenanceChecklistsPage() {
  const router = useRouter();
  return <ChecklistStart onChangeWorkCentre={() => router.push("/maintenance-dashboard")} />;
}
