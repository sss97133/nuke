// concierge-notify — the ping that makes the loop real.
//
// The audit's #1 blocker (2026-07-18): the app takes real requests and NOTHING
// tells a human. Five real orders sat 16 days in a queue no one consumed.
// This function is the cure's first half: every few minutes it sweeps for
// concierge activity newer than the last digest and emails the house.
//
// Ledger = admin_notifications rows (kind 'concierge_digest') — no schema
// changes, idempotent: each run sweeps strictly after the last digest's
// created_at and only writes a digest row when it actually sent mail.
// Answerer default: the operator (owner ruling 2026-07-19: "keep going",
// nothing gates on anyone else's timing). Jenny becomes additive by adding
// her address to NOTIFY_TO.

import { createClient } from "jsr:@supabase/supabase-js@2";

const supabase = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
);

const NOTIFY_TO = ["shkylar@gmail.com"];
const FROM = "L'Officiel Concierge <noreply@nuke.ag>";
const STUDIO = "https://lofficiel-concierge.vercel.app/studio";

Deno.serve(async (_req: Request) => {
  try {
    // Watermark lives on the HOUSE org's metadata (admin_notifications is
    // nuke's enum-constrained admin queue — wrong home; two constraint
    // rejections taught that). First run: 30 days back.
    const HOUSE = "eeff72cc-f871-414d-923b-13bb053267e4";
    const { data: houseRow } = await supabase
      .from("organizations").select("metadata").eq("id", HOUSE).single();
    const houseMeta = (houseRow?.metadata ?? {}) as Record<string, unknown>;
    const since = (houseMeta.concierge_digest_watermark as string)
      ?? new Date(Date.now() - 30 * 864e5).toISOString();

    const [{ data: inquiries }, { data: quotes }, { data: tasks }] = await Promise.all([
      supabase.from("concierge_inquiries")
        .select("id, subject_kind, subject, message, created_at")
        .gt("created_at", since).order("created_at"),
      supabase.from("concierge_quotes")
        .select("id, status, request_summary, guest_count, arrival_date, created_at")
        .gt("created_at", since).order("created_at"),
      supabase.from("agent_tasks")
        .select("id, title, created_at")
        .eq("agent_type", "concierge-sourcing").eq("status", "pending")
        .gt("created_at", since).order("created_at"),
    ]);

    const nI = inquiries?.length ?? 0, nQ = quotes?.length ?? 0, nT = tasks?.length ?? 0;
    if (nI + nQ + nT === 0) {
      return new Response(JSON.stringify({ swept_since: since, sent: false }), {
        headers: { "Content-Type": "application/json" },
      });
    }

    const esc = (s: unknown) =>
      String(s ?? "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
    const li = (rows: string[]) => rows.map((r) => `<li style="margin:4px 0">${r}</li>`).join("");
    const html = `
      <div style="font-family:Georgia,serif;color:#131312;max-width:560px">
        <p style="letter-spacing:.12em;font-size:11px;color:#8a8a86">L'OFFICIEL ST BARTH · THE HOUSE</p>
        <h2 style="font-weight:500">Requests waiting on the house</h2>
        ${nQ ? `<h3 style="font-size:13px">Orders (${nQ})</h3><ul style="padding-left:18px;font-size:13px">${
          li(quotes!.map((q) => `<b>${esc(q.request_summary ?? "order")}</b> · ${esc(q.status)} · ${esc(String(q.created_at).slice(0, 10))}`))}</ul>` : ""}
        ${nI ? `<h3 style="font-size:13px">Inquiries (${nI})</h3><ul style="padding-left:18px;font-size:13px">${
          li(inquiries!.map((i) => `<b>${esc(i.subject)}</b> — ${esc(String(i.message ?? "").slice(0, 120))}`))}</ul>` : ""}
        ${nT ? `<h3 style="font-size:13px">Sourcing to confirm (${nT})</h3><ul style="padding-left:18px;font-size:13px">${
          li(tasks!.map((t) => esc(t.title)))}</ul>` : ""}
        <p style="margin-top:16px"><a href="${STUDIO}" style="color:#de0017">Open the desk</a></p>
      </div>`;

    // LEDGER FIRST (overnight lesson 2026-07-19: the insert failed silently
    // on a NOT NULL action_required and the cron re-emailed the same digest
    // every 5 minutes all night). If the ledger row can't land, we do NOT
    // email — a missed digest beats a spam loop.
    const { error: ledgerErr } = await supabase.from("organizations")
      .update({ metadata: { ...houseMeta, concierge_digest_watermark: new Date().toISOString() } })
      .eq("id", HOUSE);
    if (ledgerErr) throw new Error(`watermark update failed: ${ledgerErr.message}`);

    const resendKey = Deno.env.get("RESEND_API_KEY");
    if (!resendKey) throw new Error("RESEND_API_KEY unset");
    const send = await fetch("https://api.resend.com/emails", {
      method: "POST",
      headers: { Authorization: `Bearer ${resendKey}`, "Content-Type": "application/json" },
      body: JSON.stringify({
        from: FROM, to: NOTIFY_TO,
        subject: `The house has ${nQ + nI + nT} waiting — ${[nQ && `${nQ} orders`, nI && `${nI} inquiries`, nT && `${nT} sourcing`].filter(Boolean).join(", ")}`,
        html,
      }),
    });
    if (!send.ok) throw new Error(`resend ${send.status}: ${await send.text()}`);

    return new Response(JSON.stringify({ swept_since: since, sent: true, quotes: nQ, inquiries: nI, tasks: nT }), {
      headers: { "Content-Type": "application/json" },
    });
  } catch (e) {
    console.error("concierge-notify:", e);
    return new Response(JSON.stringify({ error: String((e as Error)?.message ?? e) }), { status: 500 });
  }
});
