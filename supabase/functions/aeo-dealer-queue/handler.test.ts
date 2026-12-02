import { assertEquals, assertMatch, assertStringIncludes } from "jsr:@std/assert@1";
import { handleDealerQueueRequest } from "./handler.ts";
import {
  batMemberUrl,
  draftOutreachNote,
  mapDealerRow,
  mapQueue,
  parseWeekParam,
  queueStatus,
  utcMonday,
} from "./map.ts";

function denied(status: number, body: Record<string, string>) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

function loadQueue() {
  let calledWith: string | null | undefined = Symbol("unset") as unknown as string | null;
  const fn = (week: string | null) => {
    calledWith = week;
    return Promise.resolve({
      week_start: "2026-11-30",
      dealers: [{ source: "bat", handle: "roverauto", contact_status: "needs_enrichment" }],
      enrichment: [],
      rates: [{ week_start: "2026-11-30", source: "bat", new_dealer: 18, new_private: 197 }],
    });
  };
  return { fn, get calledWith() { return calledWith; }, get called() { return calledWith !== (Symbol("unset") as unknown as string | null); } };
}

Deno.test("snaps mid-week dates to the UTC Monday", () => {
  assertEquals(utcMonday("2026-12-01"), "2026-11-30");
  assertEquals(utcMonday("2026-11-30"), "2026-11-30");
  assertEquals(parseWeekParam(null), { week: null });
  assertEquals(parseWeekParam("2026-12-01"), { week: "2026-11-30" });
  assertMatch(parseWeekParam("not-a-date").error ?? "", /YYYY-MM-DD/);
  assertMatch(parseWeekParam("2026-13-40").error ?? "", /YYYY-MM-DD/);
});

Deno.test("builds a BaT member link and leaves a non-BaT handle unlinked", () => {
  assertEquals(batMemberUrl("bat", "autobahn_south"), "https://bringatrailer.com/member/autobahn_south/");
  assertEquals(batMemberUrl("cab", "someone"), null);
});

Deno.test("marks org/monitor contact as matched and fills the draft note", () => {
  const row = mapDealerRow({
    source: "bat",
    handle: "DealerCo",
    contact_status: "matched",
    contact_match_via: "organizations_exact_name",
    website: "https://dealer.example",
    vehicle_year: 2019,
    vehicle_make: "Mercedes-Benz",
    vehicle_model: "Interstate 24GT 4×4",
    vehicle_url: "https://nuke.ag/vehicle/abc",
    first_seen: "2026-11-30T19:12:00+00",
  });
  assertEquals(row.status, "matched");
  assertEquals(row.website, { value: "https://dealer.example", source_url: null });
  assertEquals(row.bat_member_url, "https://bringatrailer.com/member/DealerCo/");
  assertStringIncludes(row.draft_note ?? "", "Hi DealerCo,");
  assertStringIncludes(row.draft_note ?? "", "https://nuke.ag/vehicle/abc");
  assertStringIncludes(row.draft_note ?? "", "your 2019 Mercedes-Benz Interstate 24GT 4×4 on Nuke");
  assertStringIncludes(row.draft_note ?? "", "Skylar");
});

Deno.test("keeps listing candidates from being matches and records source links", () => {
  const row = mapDealerRow(
    { source: "bat", handle: "westminster", contact_status: "needs_enrichment", vehicle_url: "https://nuke.ag/vehicle/1" },
    {
      source: "bat",
      handle: "westminster",
      listing_status: "candidate",
      listing_matched_name: "Westminster Motors",
      listing_source_url: "https://www.westminstermotors.ca/contact",
      website: "https://www.westminstermotors.ca/",
      website_source_url: "https://www.westminstermotors.ca/contact",
      email: "info@westminstermotors.ca",
      email_source_url: "https://www.westminstermotors.ca/contact",
      location: "North York, ON",
      location_source_url: "https://www.westminstermotors.ca/contact",
    },
  );
  assertEquals(row.status, "candidate");
  assertEquals(row.website, {
    value: "https://www.westminstermotors.ca/",
    source_url: "https://www.westminstermotors.ca/contact",
  });
  assertEquals(row.email.value, "info@westminstermotors.ca");
  assertEquals(row.listing_matched_name, "Westminster Motors");
});

Deno.test("promotes an exact listing match and leaves empty contact as needs_enrichment", () => {
  assertEquals(
    queueStatus({ contact_status: "needs_enrichment" }, { listing_status: "match", contact_status: "matched" }),
    "matched",
  );
  assertEquals(queueStatus({ contact_status: "needs_enrichment" }, null), "needs_enrichment");
  assertEquals(draftOutreachNote({ handle: "x" }), null);
});

Deno.test("joins enrichment onto function rows by source and handle", () => {
  const rows = mapQueue(
    [{ source: "bat", handle: "autobahn_south", contact_status: "needs_enrichment" }],
    [{ source: "bat", handle: "autobahn_south", listing_status: "match", contact_status: "matched", website: "https://www.autobahnsouth.com/" }],
  );
  assertEquals(rows.length, 1);
  assertEquals(rows[0].status, "matched");
  assertEquals(rows[0].website.value, "https://www.autobahnsouth.com/");
});

Deno.test("auth gate returns 401 when the write guard refuses, and does not load the queue", async () => {
  let loaded = false;
  const res = await handleDealerQueueRequest(
    new Request("https://nuke.ag/functions/v1/aeo-dealer-queue", { method: "POST", body: "{}" }),
    {
      requireWriteAuth: async () => denied(401, { error: "unauthorized" }),
      requireAdminOrService: async () => { throw new Error("admin gate must not run"); },
      loadQueue: async () => { loaded = true; throw new Error("should not load"); },
    },
  );
  assertEquals(res.status, 401);
  assertEquals(loaded, false);
});

Deno.test("auth gate returns 403 for a signed-in non-admin and does not load the queue", async () => {
  let loaded = false;
  const res = await handleDealerQueueRequest(
    new Request("https://nuke.ag/functions/v1/aeo-dealer-queue", { method: "POST", body: "{}" }),
    {
      requireWriteAuth: async () => null,
      requireAdminOrService: async () => denied(403, { error: "forbidden", reason: "admins only" }),
      loadQueue: async () => { loaded = true; throw new Error("should not load"); },
    },
  );
  assertEquals(res.status, 403);
  assertEquals(await res.json(), { error: "forbidden", reason: "admins only" });
  assertEquals(loaded, false);
});

Deno.test("maps rows for an admin and never puts a service role key in the body", async () => {
  const queue = loadQueue();
  const res = await handleDealerQueueRequest(
    new Request("https://nuke.ag/functions/v1/aeo-dealer-queue", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ week: "2026-12-01" }),
    }),
    {
      requireWriteAuth: async () => null,
      requireAdminOrService: async () => null,
      loadQueue: queue.fn,
    },
  );
  assertEquals(res.status, 200);
  const body = await res.json();
  assertEquals(body.week_start, "2026-11-30");
  assertEquals(body.dealers[0].handle, "roverauto");
  assertEquals(body.dealers[0].status, "needs_enrichment");
  assertStringIncludes(body.dealers[0].bat_member_url, "/member/roverauto/");
  assertEquals(/service_role|SERVICE_ROLE|sb_secret_/i.test(JSON.stringify(body)), false);
  assertEquals(queue.calledWith, "2026-11-30");
});

Deno.test("rejects an unusable week", async () => {
  let loaded = false;
  const res = await handleDealerQueueRequest(
    new Request("https://nuke.ag/functions/v1/aeo-dealer-queue?week=nope", { method: "GET" }),
    {
      requireWriteAuth: async () => null,
      requireAdminOrService: async () => null,
      loadQueue: async () => { loaded = true; throw new Error("should not load"); },
    },
  );
  assertEquals(res.status, 400);
  assertEquals(loaded, false);
});
