// Machine Checklist System
// Explicit checklist-to-machine scheduling

export interface MachineAssignment {
  templateId: string;
  machineId: string;
  effectiveFrom: string;
  effectiveUntil?: string | null;
}

export function getApplicableMachines(
  templateId: string,
  date: string,
  assignments: MachineAssignment[]
): string[] {

  const machines = new Set<string>();

  for (const assignment of assignments) {
    if (assignment.templateId !== templateId) {
      continue;
    }

    if (date < assignment.effectiveFrom) {
      continue;
    }

    if (
      assignment.effectiveUntil &&
      date > assignment.effectiveUntil
    ) {
      continue;
    }

    machines.add(assignment.machineId);
  }

  return Array.from(machines).sort();
}

export function isMachineAssigned(
  templateId: string,
  machineId: string,
  date: string,
  assignments: MachineAssignment[]
): boolean {

  return getApplicableMachines(
    templateId,
    date,
    assignments
  ).includes(machineId);
}
