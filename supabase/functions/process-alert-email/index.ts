/**
 * PROCESS ALERT EMAIL
 *
 * Universal inbound handler for car-listing alert / newsletter emails.
 * Receives a POST (JSON from the Grok Bot inbox routine: {from, to, subject, text, html?, messageId};
 * Postmark JSON; or SendGrid Inbound Parse multipart), detects the source, resolves the
 * email service's click-tracking redirects to the real listing URLs, and queues the
 * listing URLs into import_queue for the normal extractor path (process-import-queue).
 *
 * Source detection: From header, then the To +tag slug (user+dupont@...), then subject.
 * Listing patterns + sources: ./sources.ts. Link handling + redirect resolution: ./links.ts.
 * Pure extraction core (unit-tested with a fake fetch): ./alertEmail.ts.
 *
 * Tracking redirects are resolved with GET + manual redirect following (hop limit, timeout,
 * de-duplicated, capped per email). Unsubscribe / opt-out / preference links are never fetched.
 * Resolving a tracking link registers a click for that campaign on the (bot-owned) mailbox.
 *
 * Deploy: supabase functions deploy process-alert-email --no-verify-jwt
 */

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { requireAdminOrService, requireWriteAuth } from "../_shared/writeGuard.ts";
import { projectSecretKey } from "../_shared/supabaseKeys.ts";
import { extractListings, normalizeInbound, type InboundEmail } from "./alertEmail.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...corsHeaders, "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  // Writes are never anonymous: service key, signed-in user, or nothing (P0.2, 2026-09-27).
  const denied = await requireWriteAuth(req);
  if (denied) return denied;
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  // Caller class "service" (scripts/guardrails/edge-caller-classes.json): the inbox routine and webhooks call with the service key.
  const notAdmin = await requireAdminOrService(req);
  if (notAdmin) return notAdmin;

  try {
    const supabase = createClient(Deno.env.get("SUPABASE_URL")!, projectSecretKey()!);

    // Parse incoming webhook (SendGrid = form-data, Postmark/routine/generic = JSON)
    const contentType = req.headers.get("content-type") || "";
    let email: InboundEmail;
    if (contentType.includes("multipart/form-data")) {
      const formData = await req.formData();
      const body: Record<string, unknown> = {};
      for (const k of ["from", "to", "subject", "html", "text", "Message-Id"]) body[k] = formData.get(k)?.toString() || "";
      email = normalizeInbound(body);
      if (!email.from) {
        try {
          const env = JSON.parse(formData.get("envelope")?.toString() || "{}");
          if (env.from) email.from = env.from;
        } catch (_) { /* ignore */ }
      }
    } else {
      try {
        email = normalizeInbound(await req.json());
      } catch (_) {
        return json({ error: "Unsupported content type. Send multipart/form-data or JSON." }, 400);
      }
    }
    const { from, to, subject, text, html, messageId } = email;

    console.log("[alert-email] From: " + from.slice(0, 80) + " | To: " + to.slice(0, 60) + " | Subject: " + subject.slice(0, 100) + " | MsgID: " + messageId.slice(0, 40));

    // Idempotence: a message already processed is not queued again (no_urls / failed ones are retried).
    if (messageId) {
      const { data: prior } = await supabase
        .from("alert_email_log")
        .select("id, source_slug, urls_found, urls_queued")
        .eq("message_id", messageId)
        .eq("status", "processed")
        .limit(1);
      if (prior && prior.length > 0) {
        return json({ success: true, duplicate: true, source_slug: prior[0].source_slug, urls_found: prior[0].urls_found, queued: 0, message: "Message already processed" });
      }
    }

    const x = await extractListings(email);
    const source = x.source;
    const sourceName = source?.displayName || "unknown";
    console.log("[alert-email] Source: " + sourceName + " (by " + (x.detectedBy ?? "none") + ", tag " + (x.tag ?? "-") + ") | listing URLs: " + x.urls.length + " | tracking: " + JSON.stringify(x.tracking));

    if (x.urls.length === 0) {
      // Keep what was reachable but unmatched (query stripped) so a new format can be diagnosed.
      await supabase.from("alert_email_log").insert({
        from_address: from.slice(0, 500),
        subject: subject.slice(0, 500),
        source_slug: source?.slug || "unknown",
        urls_found: 0,
        message_id: messageId || null,
        status: "no_urls",
        urls: x.unmatched,
        raw_snippet: (text || html).slice(0, 2000),
      }).then(() => {}, () => {});

      return json({
        success: true,
        source: sourceName,
        source_slug: source?.slug || "unknown",
        detected_by: x.detectedBy,
        urls_found: 0,
        queued: 0,
        tracking: x.tracking,
        message: "No listing URLs found in email",
      });
    }

    const rows = x.urls.map((url) => ({
      listing_url: url,
      listing_title: x.hints.title || (x.urls.length === 1 ? subject.slice(0, 200) : "") || null,
      listing_year: x.hints.year || null,
      listing_make: x.hints.make || null,
      listing_model: x.hints.model || null,
      listing_price: x.hints.price || null,
      status: "pending",
      priority: 5, // Medium-high priority for email alerts (they're timely)
      raw_data: {
        alert_source: source?.slug || "unknown",
        alert_from: from.slice(0, 200),
        alert_subject: subject.slice(0, 300),
        alert_message_id: messageId || null,
        alert_detected_by: x.detectedBy,
        click_tracking_from: x.resolvedFrom[url]?.slice(0, 300) ?? null,
        ingested_via: "email_alert",
        ingested_at: new Date().toISOString(),
      },
    }));

    // Upsert to handle duplicates (listing_url is unique)
    const { data: inserted, error: insertError } = await supabase
      .from("import_queue")
      .upsert(rows, { onConflict: "listing_url", ignoreDuplicates: true })
      .select("id, listing_url, status");
    if (insertError) console.error("[alert-email] Insert error: " + insertError.message);

    const queuedCount = inserted?.length || 0;
    const dedupedCount = x.urls.length - queuedCount;
    console.log("[alert-email] Queued: " + queuedCount + ", Deduped: " + dedupedCount + " from " + sourceName);

    await supabase.from("alert_email_log").insert({
      from_address: from.slice(0, 500),
      subject: subject.slice(0, 500),
      source_slug: source?.slug || "unknown",
      urls_found: x.urls.length,
      urls_queued: queuedCount,
      urls_deduped: dedupedCount,
      message_id: messageId || null,
      status: insertError ? "queue_error" : "processed",
      urls: x.urls,
    }).then(() => {}, () => {});

    return json({
      success: !insertError,
      source: sourceName,
      source_slug: source?.slug || "unknown",
      detected_by: x.detectedBy,
      urls_found: x.urls.length,
      queued: queuedCount,
      deduped: dedupedCount,
      urls: x.urls,
      queue_ids: (inserted ?? []).map((r: { id: string }) => r.id),
      tracking: x.tracking,
      hints: x.hints,
      ...(insertError ? { error: insertError.message } : {}),
    });
  } catch (error: any) {
    console.error("[alert-email] Error:", error);
    // Return 200 even on error so the caller doesn't retry endlessly
    return json({ success: false, error: error.message });
  }
});
