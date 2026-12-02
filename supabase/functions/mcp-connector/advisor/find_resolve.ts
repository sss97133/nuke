// find_asset identity settlement: skip merged/deleted vehicle rows and follow
// merged_into_vehicle_id to the surviving record.

export function isRetiredFindAssetRow(row: Record<string, unknown> | null | undefined): boolean {
  if (!row) return true;
  if (row.deleted_at != null && String(row.deleted_at).trim() !== "") return true;
  const status = String(row.status ?? "").toLowerCase();
  return status === "merged" || status === "deleted";
}

export function mergedIntoVehicleId(row: Record<string, unknown> | null | undefined): string | null {
  const id = row?.merged_into_vehicle_id;
  if (typeof id !== "string") return null;
  const trimmed = id.trim();
  return trimmed.length ? trimmed : null;
}

export function pendingSurvivorIds(
  rows: Record<string, unknown>[],
  already: Iterable<string> = [],
): string[] {
  const have = new Set(Array.from(already, (id) => String(id)));
  const pending: string[] = [];
  for (const row of rows) {
    const into = mergedIntoVehicleId(row);
    if (into && !have.has(into)) {
      have.add(into);
      pending.push(into);
    }
  }
  return pending;
}

/** Drop retired rows and de-duplicate survivors. Call after any merged_into ids have been fetched. */
export function settleFindAssetRows(rows: Record<string, unknown>[]): Record<string, unknown>[] {
  const out: Record<string, unknown>[] = [];
  const seen = new Set<string>();
  for (const row of rows) {
    if (isRetiredFindAssetRow(row)) continue;
    const id = String(row.id ?? "");
    if (!id || seen.has(id)) continue;
    seen.add(id);
    out.push(row);
  }
  return out;
}

export function stripFindAssetIdentity(row: Record<string, unknown>): Record<string, unknown> {
  const { status: _s, deleted_at: _d, merged_into_vehicle_id: _m, ...rest } = row;
  return rest;
}
