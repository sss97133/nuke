import { recordListingDescription } from "./descriptionObservation.ts";

const SHA = "a".repeat(64);
const URL = "https://bringatrailer.com/listing/fixture-lot/";
const VEHICLE = "00000000-0000-4000-8000-000000000001";

// A fake client: the prior-capture lookup answers `prior`; ingest-observation records each body it is sent.
function client(prior: { id: string; content_text: string } | null) {
  const filters: Record<string, unknown> = {};
  const invoked: unknown[] = [];
  const query: any = {
    select: () => query,
    eq: (k: string, v: unknown) => { filters[k] = v; return query; },
    order: () => query,
    limit: () => query,
    maybeSingle: async () => ({ data: prior, error: null }),
  };
  return {
    filters, invoked,
    from: (_t: string) => query,
    functions: { invoke: async (_n: string, o: { body: unknown }) => {
      invoked.push(o.body);
      return { data: { success: true, observation_id: "new-observation" }, error: null };
    } },
  };
}

const input = (text: string) => ({
  vehicleId: VEHICLE, sourceUrl: URL, text, capturedAt: "2026-12-03T11:32:32.592Z",
  extractorVersion: "test", captureBasis: "direct" as const, captureSha256: SHA,
});

function equal(actual: unknown, expected: unknown, label: string) {
  if (actual !== expected) throw new Error(`${label}: expected ${String(expected)}, received ${String(actual)}`);
}

Deno.test("an unchanged recapture keeps the newest capture and lands nothing", async () => {
  const c = client({ id: "prior-observation", content_text: "Same prose." });
  const r: any = await recordListingDescription(c, input("Same prose."));
  equal(r.status, "recorded", "status");
  equal(r.duplicate, true, "duplicate");
  equal(r.unchanged, true, "unchanged");
  equal(r.observation_id, "prior-observation", "observation id");
  equal(c.invoked.length, 0, "ingest calls");
  equal(c.filters.vehicle_id, VEHICLE, "lookup vehicle");
  equal(c.filters.source_url, URL, "lookup listing");
  equal(c.filters.extraction_method, "html_description_capture", "lookup method");
  equal(c.filters.is_superseded, false, "lookup active only");
});

Deno.test("changed prose lands a new observation", async () => {
  const c = client({ id: "prior-observation", content_text: "Old prose." });
  const r: any = await recordListingDescription(c, input("New prose."));
  equal(r.status, "recorded", "status");
  equal(c.invoked.length, 1, "ingest calls");
});

Deno.test("a first capture lands", async () => {
  const c = client(null);
  const r: any = await recordListingDescription(c, input("First prose."));
  equal(r.status, "recorded", "status");
  equal(c.invoked.length, 1, "ingest calls");
});
