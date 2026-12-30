// confirm_work_session: where a person's answer about a work day lands.
//
// Readers look for two things. A yes is work_sessions.owner_confirmed_at; a no is a standing refusal, written by
// refuse_work_sessions (migration 20261230073500), which detaches the session from the car and worker. Until 2026-12-30 this tool
// wrote only status 'confirmed' or 'rejected', which no reader checks, so neither answer counted. Nobody had used it yet.
// The connector already requires an active admin or service at dispatch. A work answer
// additionally needs the person's OAuth grant to write canonical records. A service
// credential by itself names no speaker. Keep the recording client separate.
import { callerUserId, type Rpc } from "./callerRelay.ts";
import { scopeAllowsWriteTier } from "../_shared/scopeGrammar.ts";
import type { CallerContext } from "./ownerStatements.ts";

/** work: no work was done that day. car: the photos show another car. date: it happened on another day. */
export const REFUSAL_REASONS = ["work", "car", "date"] as const;
export type RefusalReason = typeof REFUSAL_REASONS[number];
export type WorkDay = { user_id: string | null; refusal_id: string | null; status: string };

const NOT_THEIRS = "Only the person whose work day it is can answer for it.";

export function refusalReason(value: unknown): RefusalReason | null {
  return REFUSAL_REASONS.find((r) => r === value) ?? null;
}

/** Validate before the privileged lookup. A caller-supplied actor or missing answer cannot become testimony. */
type WorkDayRequest = { person: string; decision: "confirm" | "amend" | "reject"; reason: RefusalReason | null;
  saidAt: string | null; operator: { via: "mcp-connector"; agent: string | null } };
export function workDayRequest(args: Record<string, unknown>, caller?: CallerContext): WorkDayRequest | { error: string } {
  const person = callerUserId(caller);
  if (!person || !caller?.oauthToken || !scopeAllowsWriteTier(caller.scopes, "canonical")) {
    return { error: "Answer in the signed-in work record or use your own login with write:canonical." };
  }
  if (Object.hasOwn(args, "confirmed_by")) return { error: "The login identifies the person. Omit confirmed_by." };
  const decision = args.decision;
  if (decision !== "confirm" && decision !== "amend" && decision !== "reject") {
    return { error: "Explicitly choose confirm, amend or reject." };
  }
  const reason = refusalReason(args.reason);
  if (decision === "reject" ? !reason : Object.hasOwn(args, "reason")) {
    return { error: "Give a reason only for reject. Choose work, car or date." };
  }
  // An undated retry after an undo would otherwise become a fresh refusal.
  const saidAt = typeof args.said_at === "string" ? args.said_at : null;
  if (decision === "reject") {
    if (!saidAt || !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?(?:Z|[+-]\d{2}:\d{2})$/.test(saidAt) ||
        !Number.isFinite(Date.parse(saidAt)) || Date.parse(saidAt) > Date.now()) {
      return { error: "For reject, supply the original decision time with its time zone. Keep it unchanged on retry." };
    }
  } else if (Object.hasOwn(args, "said_at")) {
    return { error: "Only a refusal takes said_at." };
  }
  const amounts = ["labor_hours", "labor_rate", "total_labor_cost", "total_parts_cost"].filter(k => Object.hasOwn(args, k));
  if (Object.hasOwn(args, "total_job_cost") || (decision === "amend") !== (amounts.length > 0) ||
      amounts.some(k => typeof args[k] !== "number" || !Number.isFinite(args[k]) || (args[k] as number) < 0)) {
    return { error: "Only amend takes numbers. Give a nonnegative correction and omit the computed total." };
  }
  if ((amounts.includes("labor_hours") && amounts.includes("total_labor_cost")) ||
      (amounts.includes("labor_rate") && !amounts.includes("labor_hours") && !amounts.includes("total_labor_cost"))) {
    return { error: "Correct hours or the labor total. A new rate alone cannot determine the cost." };
  }
  return { person, decision, reason, saidAt, operator: { via: "mcp-connector", agent: caller.agent ?? null } };
}

export function whoAnswers(day: WorkDay, decision: string, person: string): { person: string } | { error: string } {
  if (!day.refusal_id && day.user_id !== person) return { error: NOT_THEIRS };
  if (day.refusal_id && decision !== "reject") {
    return { error: "This work day is marked wrong. Take that back before confirming." };
  }
  if (!["derived", "auto_inferred", "completed", "confirmed"].includes(day.status)) {
    return { error: "This work day is closed or unavailable." };
  }
  // With a standing refusal the database verifies the original person under lock.
  return { person };
}

/** What a yes writes, beside the tool's own status and numbers. */
export function yesFields(person: string, at: string): { owner_confirmed_at: string; owner_confirmed_by: string } {
  return { owner_confirmed_at: at, owner_confirmed_by: person };
}

/** Records the no. The database decides: it writes, says it was already written, or says why it wrote nothing. */
export async function refuseWorkDay(rpc: Rpc, id: string, reason: RefusalReason, person: string, saidAt: string):
  Promise<{ status: string } | { error: string }> {
  const { data, error } = await rpc("refuse_work_sessions", { p_session_ids: [id], p_reason: reason, p_person: person, p_said_at: saidAt });
  if (error) {
    const message = typeof error === "object" && "message" in error ? String((error as { message: unknown }).message) : "no reason given";
    return { error: `The refusal was not recorded: ${message}` };
  }
  const answers = (data as { sessions?: Array<{ session_id?: string; status?: string }> } | null)?.sessions;
  const status = Array.isArray(answers) ? answers.find((a) => a.session_id === id.toLowerCase())?.status : undefined;
  if (status === "refused" || status === "changed" || status === "already_refused") return { status };
  if (status === "finalized") return { error: "This job is closed, so the day cannot be marked wrong." };
  if (status === "not_yours") return { error: NOT_THEIRS };
  return { error: `The refusal was not recorded: the database answered ${status ?? "nothing"}.` };
}
