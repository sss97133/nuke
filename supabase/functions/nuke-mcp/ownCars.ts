// add_car_fact and add_car_photos: what a person's own assistant may put on a car. The person is the login's. The car must
// be one they may edit (user_can_edit_vehicle, the rule the app uses), asked before anything is sent or stored.
import { callerMayEditVehicle, scopedObservation } from "../mcp-connector/callerRelay.ts";
import type { CallerContext, Rpc } from "../mcp-connector/ownerStatements.ts";
import { ADD_CAR_FACT, FACT_KINDS, MAX_PHOTOS } from "./tools.ts";

export type ToolResult = { content: Array<{ type: "text"; text: string }>; isError?: boolean };
export const ok = (data: unknown): ToolResult => ({ content: [{ type: "text", text: JSON.stringify(data) }] });
export const fail = (error: string): ToolResult => ({ content: [{ type: "text", text: JSON.stringify({ error }) }], isError: true });

export interface CarDeps {
  rpc: Rpc;
  /** ingest-observation, the one writer of facts. */
  fileFact: (body: Record<string, unknown>) => Promise<{ ok: boolean; data: unknown }>;
  insertPhoto: (row: Record<string, unknown>) => PromiseLike<{ error: { message: string; code?: string } | null }>;
}

/** The person's words as their assistant passed them on: trusted below what they type themselves. Fixed here, never an argument. */
const FACT_SOURCE = "agent-submission";
const NOT_THEIRS = "That is not a car this person can add to. Use a vehicle_id from my_garage, or add_my_car first.";
const day = (s: unknown) => typeof s === "string" && /^\d{4}-\d{2}-\d{2}$/.test(s) && !Number.isNaN(Date.parse(s)) && new Date(s).toISOString().startsWith(s);

export async function callOwnCar(tool: string, args: Record<string, unknown>, caller: CallerContext, deps: CarDeps): Promise<ToolResult> {
  const vehicle = typeof args.vehicle_id === "string" ? args.vehicle_id : null;
  return tool === ADD_CAR_FACT ? await addFact(vehicle, args, caller, deps) : await addPhotos(vehicle, args, caller, deps);
}

async function addFact(vehicle: string | null, args: Record<string, unknown>, caller: CallerContext, deps: CarDeps): Promise<ToolResult> {
  const text = typeof args.text === "string" ? args.text.trim() : "";
  if (!(FACT_KINDS as readonly unknown[]).includes(args.kind)) return fail(`kind must be one of ${FACT_KINDS.join(", ")}`);
  if (text.length < 3 || text.length > 4000) return fail("text must be 3 to 4000 characters, in the person's words");
  if (args.happened_on !== undefined && !day(args.happened_on)) return fail("happened_on must be a real day, YYYY-MM-DD, or left out");
  if (!(await callerMayEditVehicle(deps.rpc, caller, vehicle))) return fail(NOT_THEIRS);
  const { body } = await scopedObservation(deps.rpc, caller, {
    vehicle_id: vehicle,
    source_slug: FACT_SOURCE,
    kind: args.kind,
    content_text: text,
    // The person's day when they gave one, otherwise the day it was said. Never the minute: the time is part of what makes
    // two facts the same, so a retry would file the same words twice.
    observed_at: args.happened_on ?? new Date().toISOString().slice(0, 10),
    structured_data: { day_given: args.happened_on !== undefined },
  });
  const filed = await deps.fileFact(body);
  if (!filed.ok) return fail("The fact was not saved. Try again; the same words on the same day are kept once.");
  const d = (filed.data ?? {}) as Record<string, unknown>;
  return ok({ saved: true, vehicle_id: vehicle, observation_id: d.observation_id ?? null, already_there: d.duplicate === true });
}

async function addPhotos(vehicle: string | null, args: Record<string, unknown>, caller: CallerContext, deps: CarDeps): Promise<ToolResult> {
  const photos = Array.isArray(args.photos) ? args.photos as Array<Record<string, unknown>> : [];
  if (!photos.length || photos.length > MAX_PHOTOS) return fail(`photos must hold 1 to ${MAX_PHOTOS} pictures`);
  if (!(await callerMayEditVehicle(deps.rpc, caller, vehicle))) return fail(NOT_THEIRS);
  const results = await Promise.all(photos.map(async (p) => {
    const url = publicPicture(p?.url);
    if (!url) return { url: p?.url ?? null, saved: false, why: "needs a public https address" };
    const taken = typeof p.taken_at === "string" && !Number.isNaN(Date.parse(p.taken_at)) ? new Date(p.taken_at).toISOString() : null;
    const { error } = await deps.insertPhoto({
      image_url: url,
      vehicle_id: vehicle,
      user_id: caller.userId,
      documented_by_user_id: caller.userId,
      source: "ai_ingest",
      is_external: true,
      file_name: decodeURIComponent(new URL(url).pathname.split("/").pop() || "photo").slice(0, 200),
      ai_processing_status: "pending",
      ...(taken ? { taken_at: taken } : {}),
      ...(typeof p.caption === "string" && p.caption.trim() ? { caption: p.caption.trim().slice(0, 500) } : {}),
    });
    if (!error) return { url, saved: true };
    return error.code === "23505" ? { url, saved: true, already_there: true } : { url, saved: false, why: "could not be saved; try again" };
  }));
  const saved = results.filter((r) => r.saved).length;
  const answer = { vehicle_id: vehicle, saved, not_saved: results.length - saved, photos: results };
  return saved ? ok(answer) : { ...ok({ error: "No photo was saved.", ...answer }), isError: true };
}

/** An https address on a public host. Nuke reads the picture later, so an address inside a private network is refused. */
export function publicPicture(value: unknown): string | null {
  if (typeof value !== "string" || value.length > 2000) return null;
  try {
    const u = new URL(value);
    const host = u.hostname.toLowerCase();
    if (u.protocol !== "https:" || u.username || u.password || (u.port && u.port !== "443")) return null;
    if (!host.includes(".") || host.startsWith("[") || /^[\d.]+$/.test(host) || /\.(local|internal|localhost|lan|home|arpa)\.?$/.test(host)) return null;
    decodeURIComponent(u.pathname);
    return u.toString();
  } catch {
    return null;
  }
}
