"use client";

import { Suspense } from "react";
import { useSearchParams } from "next/navigation";
import { ChecklistStart } from "@/components/checklist-start";

function NewChecklistContent() {
  const searchParams = useSearchParams();
  return <ChecklistStart preselectedMachineId={searchParams.get("machineId") || ""} preselectedTemplateId={searchParams.get("templateId") || ""} />;
}

export default function NewChecklistPage() {
  return (
    <Suspense fallback={<div>Loading checklists...</div>}>
      <NewChecklistContent />
    </Suspense>
  );
}
