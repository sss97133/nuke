// concierge-house — the house's hands.
//
// The return stroke of the loop: requests land as quotes, and until now
// nothing answered. This organ is what the house-side console speaks to:
//   board    — every open request, lines + sourcing state + story
//   propose  — the house answers: confirmed with the venue, price spoken,
//              quote → 'proposed'; writes a trip event (witnessed labor —
//              the commission's evidence) and stands up the fulfillment
//              milestone ladder; completes the sourcing task
//   whisper  — the ear: one line becomes a dated, sourced pulse row
//
// Door: x-house-key (HOUSE_DOOR_KEY secret) — house devices only.
// The bind gate is untouched: 'proposed' is NOT payable; money still cannot
// move until bindability is real. This organ makes the thread ANSWER —
// binding stays the gate's law.

import { createClient } from "jsr:@supabase/supabase-js@2";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-house-key",
  "Content-Type": "application/json",
};

const LADDER = ["confirm_availability", "hold_price", "deposit", "confirm_booking", "deliver"];

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  const houseKey = Deno.env.get("HOUSE_DOOR_KEY");
  if (!houseKey || req.headers.get("x-house-key") !== houseKey) {
    return new Response(JSON.stringify({ error: "house door" }), { status: 401, headers: CORS });
  }
  const supabase = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const body = await req.json().catch(() => ({}));
  const action = body.action as string;

  // ── the board ─────────────────────────────────────────────────────────────
  if (action === "board") {
    const { data: quotes, error } = await supabase
      .from("concierge_quotes")
      .select("id, status, request_summary, arrival_date, departure_date, guest_count, line_items, created_at")
      .in("status", ["draft", "assembling", "proposed"])
      .order("created_at", { ascending: false })
      .limit(40);
    if (error) return new Response(JSON.stringify({ error: error.message }), { status: 500, headers: CORS });

    const ids = (quotes ?? []).map((q) => q.id);
    const [{ data: tasks }, { data: events }, { data: miles }] = await Promise.all([
      supabase.from("agent_tasks").select("id, title, status, metadata").in("metadata->>quote_id", ids),
      supabase.from("concierge_trip_events").select("quote_id, event_type, title, event_date, actor").in("quote_id", ids).order("event_date"),
      supabase.from("concierge_fulfillment_milestones").select("quote_id, sequence, milestone_type, status").in("quote_id", ids).order("sequence"),
    ]);
    return new Response(JSON.stringify({
      quotes: (quotes ?? []).map((q) => ({
        ...q,
        lines: Array.isArray(q.line_items) ? q.line_items.length : 0,
        tasks: (tasks ?? []).filter((t) => (t.metadata as Record<string, unknown>)?.quote_id === q.id)
          .map((t) => ({ id: t.id, title: t.title, status: t.status })),
        story: (events ?? []).filter((e) => e.quote_id === q.id),
        milestones: (miles ?? []).filter((m) => m.quote_id === q.id),
      })),
    }), { headers: CORS });
  }

  // ── the answer ────────────────────────────────────────────────────────────
  if (action === "propose") {
    const { quote_id, spoken_price, currency, note, labor_minutes } = body;
    const { data: quote, error: qErr } = await supabase
      .from("concierge_quotes")
      .select("id, status, request_summary, line_items")
      .eq("id", quote_id).single();
    if (qErr || !quote) return new Response(JSON.stringify({ error: "quote not found" }), { status: 404, headers: CORS });
    if (!["draft", "assembling"].includes(quote.status)) {
      return new Response(JSON.stringify({ error: `cannot propose from '${quote.status}'` }), { status: 409, headers: CORS });
    }

    // the witnessed work: the house confirmed with the venue
    const { data: ev, error: evErr } = await supabase.from("concierge_trip_events").insert({
      quote_id,
      event_type: body.event_type ?? "house_confirmed",
      title: body.title ?? "The house confirmed with the venue",
      description: note ?? null,
      actor: body.actor ?? "house",
      labor_minutes: labor_minutes ?? null,
      cost_amount: spoken_price ?? null,
      cost_currency: spoken_price ? (currency ?? "EUR") : null,
      method: "operator_confirmation",
    }).select("id").single();
    if (evErr) return new Response(JSON.stringify({ error: evErr.message }), { status: 500, headers: CORS });

    // stand the ladder up (idempotent per quote), first rung completed
    const { data: existing } = await supabase.from("concierge_fulfillment_milestones")
      .select("id").eq("quote_id", quote_id).limit(1);
    if (!existing?.length) {
      await supabase.from("concierge_fulfillment_milestones").insert(
        LADDER.map((m, i) => ({
          quote_id, sequence: i + 1, milestone_type: m,
          status: i === 0 ? "completed" : "pending",
          completed_at: i === 0 ? new Date().toISOString() : null,
          completed_by: i === 0 ? (body.actor ?? "house") : null,
          evidence_ref: i === 0 ? `trip_event:${ev.id}` : null,
        })),
      );
    }

    const { error: upErr } = await supabase.from("concierge_quotes")
      .update({ status: "proposed" }).eq("id", quote_id);
    if (upErr) return new Response(JSON.stringify({ error: upErr.message }), { status: 500, headers: CORS });

    // the sourcing task is answered
    await supabase.from("agent_tasks")
      .update({ status: "completed" })
      .eq("metadata->>quote_id", quote_id)
      .neq("status", "completed");

    return new Response(JSON.stringify({ ok: true, quote_id, status: "proposed", trip_event: ev.id }), { headers: CORS });
  }

  // ── the ear ───────────────────────────────────────────────────────────────
  if (action === "whisper") {
    const { org_id, headline, note, hours } = body;
    if (!headline) return new Response(JSON.stringify({ error: "headline required" }), { status: 400, headers: CORS });
    const now = new Date();
    const { data, error } = await supabase.from("concierge_pulse").insert({
      org_id: org_id ?? null,
      headline,
      note: note ?? null,
      starts_at: now.toISOString(),
      ends_at: new Date(now.getTime() + (Number(hours) || 12) * 3600_000).toISOString(),
      source: "whisper",
      trust: "T1",
      created_by: body.actor ?? "house",
    }).select("id, ends_at").single();
    if (error) return new Response(JSON.stringify({ error: error.message }), { status: 500, headers: CORS });
    return new Response(JSON.stringify({ ok: true, pulse: data }), { headers: CORS });
  }

  return new Response(JSON.stringify({ error: `unknown action: ${action}` }), { status: 400, headers: CORS });
});
