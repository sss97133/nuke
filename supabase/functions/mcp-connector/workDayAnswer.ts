// confirm_work_session: where a person's answer about a work day lands.
//
// Readers look for two things. A yes is work_sessions.owner_confirmed_at; a no is a standing refusal, written by
// refuse_work_sessions (migration 20261230070000), which takes the day out of every total. Until 2026-12-30 this tool
// wrote only status 'confirmed' or 'rejected', which no reader checks, so neither answer counted. Nobody had used it yet.
// The person comes from the credential, never from an argument. The service key answers for the person whose day it is,
// and the refusal records that a tool said it.
import { callerUserId, isServiceCaller, type Rpc } from "./callerRelay.ts";
import type { CallerContext } from "./ownerStatements.ts";

/** work: no work was done that day. car: the photos show another car. date: it happened on another day. */
export const REFUSAL_REASONS = ["work", "car", "date"] as const;
export type RefusalReason = typeof REFUSAL_REASONS[number];
export type WorkDay = { user_id: string | null; refusal_id: string | null };

const NOT_THEIRS = "Only the person whose work day it is can answer for it.";

export function refusalReason(value: unknown): RefusalReason | null {
  if (value === undefined || value === null || value === "") return "work";
  return REFUSAL_REASONS.find((r) => r === value) ?? null;
}

/** Whose word this is, or why this caller cannot give it. A refused day names no person until it is taken back. */
export function whoAnswers(day: WorkDay, decision: string, caller: CallerContext | undefined): { person: string } | { error: string } {
  if (day.refusal_id && decision !== "reject") {
    return { error: "This work day is marked wrong by its person. They take that back first; then it can be confirmed." };
  }
  const person = callerUserId(caller) ?? (isServiceCaller(caller) ? day.user_id : null);
  if (!person) return { error: day.refusal_id ? "This work day is already marked wrong." : NOT_THEIRS };
  if (!day.refusal_id && day.user_id !== person) return { error: NOT_THEIRS };
  return { person };
}

/** What a yes writes, beside the tool's own status and numbers. */
export function yesFields(person: string, at: string): { owner_confirmed_at: string; owner_confirmed_by: string } {
  return { owner_confirmed_at: at, owner_confirmed_by: person };
}

/** Records the no. The database decides: it writes, says it was already written, or says why it wrote nothing. */
export async function refuseWorkDay(rpc: Rpc, id: string, reason: RefusalReason, person: string):
  Promise<{ status: string } | { error: string }> {
  const { data, error } = await rpc("refuse_work_sessions", { p_session_ids: [id], p_reason: reason, p_person: person });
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
