export function isMaintenanceCentre(name: string | null | undefined): boolean {
  return name?.trim().toLowerCase() === "maintenance";
}

export function compatibleMachines<T extends { id: string; work_centre_id: string | null }>(
  template: { machine_id: string | null; work_centre_id: string | null },
  machines: readonly T[],
): T[] {
  return machines.filter(machine =>
    (!template.machine_id || template.machine_id === machine.id) &&
    (!template.work_centre_id || template.work_centre_id === machine.work_centre_id));
}
