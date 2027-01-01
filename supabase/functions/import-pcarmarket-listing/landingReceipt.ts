// One captured lot can write a car without writing the auction episode. Do not equate
// HTTP 200 or the car id with an episode receipt, nor close a held identity revision.
export type LandingReceipt =
  | { kind: "landed"; vehicleId: string; eventId: string }
  | { kind: "held"; vehicleId?: string; message: string; missing: string[]; reason: "bad_data" | "duplicate_key" | "parser_gap" | "unlinked_capture" | "other"; next: "relink" | "wait" | "retry" | "reparse_retained"; detail: Record<string, unknown> }
  | { kind: "failed"; message: string };

type ImportResponse = {
  success?: boolean;
  vehicle_id?: string | null;
  event_id?: string | null;
  episode_vehicle_id?: string | null;
  event_write_error?: string | null;
  episode_refused?: { reason?: string; detail?: string } | null;
  refused?: string;
  error?: string;
  result_not_stated?: boolean;
  pair_not_filed?: string | null;
  vin_held?: boolean;
  vin_held_by_vehicle_id?: string | null;
  url_held_by_vehicle_id?: string | null;
};

export function pcmLandingReceipt(httpOk: boolean, status: number, out: ImportResponse, snapshotId: string | null): LandingReceipt {
  const vehicleId = out.vehicle_id || undefined;
  const eventId = out.event_id;
  // The pending VIN-pair writer can report a failed pair independently of a successful episode.
  // Keep that writer's retry disposition, rather than closing its revision or changing it to relink.
  if (out.pair_not_filed) return {
    kind: "held", vehicleId, message: "VIN pair evidence not filed", missing: ["vin"],
    reason: "other", next: "retry", detail: { reason: "vin_pair_not_filed", error: out.pair_not_filed.slice(0, 300),
      ...(out.vin_held_by_vehicle_id ? { vin_held_by_vehicle_id: out.vin_held_by_vehicle_id } : {}) },
  };
  if (!httpOk || out.success !== true) return { kind: "failed", message: `import ${status}: ${out.error ?? out.refused ?? "failed"}` };
  if (out.episode_refused) return {
    kind: "held", vehicleId, message: "auction episode identity refused", missing: ["identity_match"],
    reason: "bad_data", next: "relink", detail: { reason: out.episode_refused.reason ?? "episode_refused" },
  };
  if (out.event_write_error) return { kind: "failed", message: `import ${status}: ${out.event_write_error}` };
  if (out.vin_held || out.vin_held_by_vehicle_id || out.url_held_by_vehicle_id ||
      (eventId && out.episode_vehicle_id !== vehicleId)) return {
    kind: "held", vehicleId, message: "auction lot identity unresolved", missing: ["identity_match"],
    reason: "duplicate_key", next: "relink",
    detail: { event_id: eventId ?? null, episode_vehicle_id: out.episode_vehicle_id ?? null,
      ...(out.vin_held_by_vehicle_id ? { vin_held_by_vehicle_id: out.vin_held_by_vehicle_id } : {}),
      ...(out.url_held_by_vehicle_id ? { discovery_url_held_by_vehicle_id: out.url_held_by_vehicle_id } : {}) },
  };
  if (out.result_not_stated) return {
    kind: "held", vehicleId, message: "auction result not stated by captured page", missing: ["landing"],
    reason: "parser_gap", next: "wait", detail: { reason: "result_not_stated" },
  };
  if (!eventId || !vehicleId || out.episode_vehicle_id !== vehicleId) return {
    kind: "failed", message: `import ${status}: no written auction episode receipt`,
  };
  if (!snapshotId) return {
    kind: "held", vehicleId, message: "auction episode written without a retained capture link", missing: ["landing"],
    reason: "unlinked_capture", next: "wait", detail: { event_id: eventId, reason: "capture_not_retained" },
  };
  return { kind: "landed", vehicleId, eventId };
}
