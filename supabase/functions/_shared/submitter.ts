/**
 * Whose row an observation is.
 *
 * What a person sends lands with their account in vehicle_observations.submitted_by_user_id, in the insert itself, so row
 * security (vo_user_row_private_read) closes it from the first moment. A writer that holds the service key and passes a
 * person's row on names them in the body's submitted_by_user_id; the door (ingest-observation) decides with submitterOf.
 */

const ACCOUNT_ID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** The carriers that call with the service key and say in observer_raw whose call they pass on. */
const CARRIERS = new Set<unknown>(["mcp-connector", "api-v1-events"]);

/** A person's account id, or null for what stands there when no person does ("service-role", "agent:…", nothing). */
export function accountId(id: unknown): string | null {
  return typeof id === "string" && ACCOUNT_ID.test(id) ? id.toLowerCase() : null;
}

/**
 * The person behind a write: the caller's own login or key, never what they say about somebody else. Only the service key
 * may name a person, in the body or, for the two carriers, in observer_raw. Null: no person is behind it.
 */
export function submitterOf(
  caller: { kind: string; userId?: string | null },
  body: { submitted_by_user_id?: unknown; observer_raw?: unknown },
): string | null {
  if (caller.kind === "user" || caller.kind === "api_key") return accountId(caller.userId);
  if (caller.kind !== "service_role") return null;
  const observer = body.observer_raw as { via?: unknown; user_id?: unknown } | null | undefined;
  return accountId(body.submitted_by_user_id) ?? (CARRIERS.has(observer?.via) ? accountId(observer?.user_id) : null);
}
