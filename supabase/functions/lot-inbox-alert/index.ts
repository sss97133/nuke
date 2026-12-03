/**
 * lot-inbox-alert: one digest to the rep of a live BaT lot when an inbox item goes stale or a new one lands in the
 * final window. What is due, to whom and when is decided in SQL (lot_inbox_alert_due_v1, rule row
 * lot_inbox_alert_policy: waking hours, stale minutes, final-window hours, gap between digests); this function only
 * resolves the recipient (policy channel 'sms': the profile phone, falling back to the account email when none is on
 * file; 'email': the account email), sends through the outbound gate (_shared/outbound.ts) and records the outcome
 * (lot_inbox_alert_record_v1). The gate decides whether anything leaves: in internal_only mode a recipient not on
 * OUTBOUND_ALLOWLIST gets a 'held' outbox row and no message. Nothing here writes to BaT or to anyone but the rep.
 * Caller: cron lot-inbox-alert (service key). Migration 20261202201500_lot_inbox.sql.
 */
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { corsHeaders } from "../_shared/cors.ts";
import { isServiceCaller, requireWriteAuth, writeAuthResponse } from "../_shared/writeGuard.ts";
import { sendOutbound } from "../_shared/outbound.ts";
import { projectSecretKey } from "../_shared/supabaseKeys.ts";

type Item = {
  inbox_id: string; reason: string; kind: string; author: string | null; minutes_open: number;
  listing_url: string; ends_at: string | null; comment: string; draft: string | null;
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...corsHeaders, "Content-Type": "application/json" } });

export function digestText(items: Item[]): { subject: string; text: string } {
  const stale = items.filter((i) => i.reason === "open_over_sla").length;
  const fresh = items.length - stale;
  const parts = [stale ? `${stale} waiting over 2 h` : "", fresh ? `${fresh} new in the final day` : ""].filter(Boolean);
  const subject = `BaT thread: ${parts.join(", ")}`;
  const lines = items.map((i, n) => {
    const head = `${n + 1}. ${i.kind} from @${i.author ?? "?"}, ${i.minutes_open} min ago${i.reason === "open_over_sla" ? " (over 2 h)" : ""}`;
    const body = `   "${i.comment.replace(/\s+/g, " ").trim()}"`;
    const draft = i.draft ? `   Draft: ${i.draft.replace(/\s+/g, " ").trim()}` : "   Draft: not written yet";
    return [head, body, draft].join("\n");
  });
  const url = items[0]?.listing_url ?? "";
  return { subject, text: `${lines.join("\n\n")}\n\nThread: ${url}\nYou post the replies; nothing is posted for you.` };
}

// A text is short: a count line, the oldest few items in one line each, the thread link. Drafts stay in the inbox.
export function smsText(items: Item[], max = 3): string {
  const stale = items.filter((i) => i.reason === "open_over_sla").length;
  const fresh = items.length - stale;
  const head = `BaT thread: ${[stale ? `${stale} waiting over 2 h` : "", fresh ? `${fresh} new in the final day` : ""]
    .filter(Boolean).join(", ")}`;
  const lines = items.slice(0, max).map((i, n) => {
    const c = i.comment.replace(/\s+/g, " ").trim();
    return `${n + 1}) @${i.author ?? "?"} ${i.kind}: ${c.length > 70 ? `${c.slice(0, 67)}...` : c}`;
  });
  const more = items.length > max ? [`+${items.length - max} more`] : [];
  return [head, ...lines, ...more, items[0]?.listing_url ?? ""].filter(Boolean).join("\n");
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  const denied = await requireWriteAuth(req, { headers: corsHeaders });
  if (denied) return denied;
  if (!(await isServiceCaller(req))) {
    return writeAuthResponse({ status: 403, reason: "service key required" }, corsHeaders);
  }
  const url = Deno.env.get("SUPABASE_URL") ?? "";
  const key = projectSecretKey() ?? "";
  if (!url || !key) return json({ error: "missing SUPABASE_URL or service key" }, 500);
  const db = createClient(url, key, { auth: { persistSession: false } });

  const { data: due, error } = await db.rpc("lot_inbox_alert_due_v1");
  if (error) return json({ error: `lot_inbox_alert_due_v1: ${error.message}` }, 500);
  if (!due?.send) return json({ sent: false, reason: due?.reason ?? "unknown" });

  const items: Item[] = due.items ?? [];
  const ids = items.map((i) => i.inbox_id);
  const reasons = items.map((i) => ({ inbox_id: i.inbox_id, reason: i.reason }));
  const { data: user, error: uErr } = await db.auth.admin.getUserById(due.recipient_user_id);
  const email = user?.user?.email ?? null;
  let phone: string | null = null;
  if (due.channel === "sms") {
    const { data: prof } = await db.from("profiles").select("phone, phone_number").eq("id", due.recipient_user_id)
      .maybeSingle();
    phone = (prof?.phone || prof?.phone_number || "").trim() || null;
  }
  const channel: "sms" | "email" = phone ? "sms" : "email";
  const to = phone ?? email;
  if ((uErr && !phone) || !to) {
    await db.rpc("lot_inbox_alert_record_v1", { p_item_ids: ids, p_reasons: reasons, p_channel: channel,
      p_status: "failed", p_error: `no phone or email for the rep: ${uErr?.message ?? "empty"}` });
    return json({ sent: false, reason: "no_recipient" }, 200);
  }
  const { subject, text } = channel === "sms" ? { subject: undefined, text: smsText(items) } : digestText(items);
  const result = await sendOutbound({ channel, to, subject, text, caller: "lot-inbox-alert",
    context: `lot_inbox items ${ids.length}` });
  const status = result.sent ? "sent" : result.held ? "held" : result.status === "suppressed" ? "suppressed" : "failed";
  const { error: rErr } = await db.rpc("lot_inbox_alert_record_v1", { p_item_ids: ids, p_reasons: reasons,
    p_channel: channel, p_status: status, p_outbox_id: result.outboxId ?? null, p_error: result.error ?? result.reason ?? null });
  if (rErr) return json({ error: `lot_inbox_alert_record_v1: ${rErr.message}`, status }, 500);
  return json({ sent: result.sent, status, channel, items: ids.length });
});
