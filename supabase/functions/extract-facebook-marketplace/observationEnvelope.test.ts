import assert from "node:assert/strict";
import {
  facebookCaptureQualified,
  facebookLedgerEnvelope,
  facebookObservationSourceIdentifier,
  FB_LISTING_EXTRACTION_METHOD,
} from "./observationEnvelope.ts";
import { writeListingObservation, type DirectInput } from "./direct.ts";
import { observationClockMicroseconds } from "../_shared/observationContentHash.ts";

const capture = {
  capture_id: "00000000-0000-4000-a000-000000000001", observed_at: "2026-10-12T05:51:00Z",
  target_url: "https://www.facebook.com/marketplace/item/123456789012345/",
  actual_url: "https://www.facebook.com/marketplace/item/123456789012345/",
  actual_region: "declared test region", retrieval_surface: "chrome_native_accessibility",
  complete: true, access_state: "available" as const, source_listed_at: "2026-10-10T00:00:00Z",
};

function body(extra: Record<string, unknown> = {}): DirectInput {
  return {
    mode: "direct", facebook_id: "123456789012345", price: 3500, current_price: 3500,
    parsed_year: 1970, parsed_make: "GMC", parsed_model: "C10", mileage: 88000,
    location: "Example City, XX", seller_name: "Example Seller",
    listing_facts: {
      method: "fb-listing-facts-v1", listed_days_ago: 2, listed_label: "Listed 2 days ago in Example City",
      title: { year: 1970, make: "GMC", model: "C10", body_style: "Pickup", doors: 2 },
      vehicle: { lines: [], title_status: "clean", condition: "good" },
    },
    ...extra,
  } as DirectInput;
}

Deno.test("envelope: item_id === source_identifier === URL id, for direct and capture submissions alike", () => {
  for (const b of [body(), body({ capture })]) {
    const env = facebookLedgerEnvelope(b, "2026-10-12T05:51:00Z");
    assert.equal(env.item_id, "123456789012345");
    assert.equal(facebookObservationSourceIdentifier(b), env.item_id);
    assert.equal(
      `https://www.facebook.com/marketplace/item/${env.item_id}/`,
      "https://www.facebook.com/marketplace/item/123456789012345/",
    );
  }
});

Deno.test("envelope: attributes carry the stated values and a verbatim string raw block", () => {
  const env = facebookLedgerEnvelope(body({ capture }), "2026-10-12T05:51:00Z");
  assert.equal(env.attributes.year, 1970);
  assert.equal(env.attributes.asking_price, 3500);
  assert.equal(env.attributes.title_status, "clean");
  assert.equal(typeof env.attributes.raw, "object");
  assert.equal(Array.isArray(env.attributes.raw), false);
  assert.equal(env.attributes.raw.year, "1970");
  assert.equal(env.attributes.raw.asking_price, "3500");
  assert.equal(env.attributes.raw.make, "GMC");
});

Deno.test("envelope: clocks are the capture's own or honestly null — listed_days_ago never becomes a clock", () => {
  const withCapture = facebookLedgerEnvelope(body({ capture }), "2026-10-12T05:51:00Z");
  assert.equal(withCapture.listed_at, "2026-10-10T00:00:00Z");
  assert.deepEqual(withCapture.source_capture, {
    capture_id: "00000000-0000-4000-a000-000000000001", observed_at: "2026-10-12T05:51:00Z",
  });
  const direct = facebookLedgerEnvelope(body(), "2026-10-12T05:51:00Z");
  assert.equal(direct.listed_at, null);
  assert.equal(direct.updated_at, null);
  assert.deepEqual(direct.source_capture, { capture_id: null, observed_at: "2026-10-12T05:51:00Z" });
  assert.equal(direct.attributes.listed_days_ago, 2);
});

Deno.test("writer input: one observation, bare item id, ledger envelope with {capture, input} retained", async () => {
  const inputs: any[] = [];
  const deps = {
    supabase: {},
    writeObservation: async (_s: any, input: any) => {
      inputs.push(input);
      return { observationId: "obs", duplicate: false, errors: [] };
    },
  };
  const out = await writeListingObservation(body({ capture }), deps, "vehicle");
  assert.equal(out.status, "written");
  assert.equal(inputs.length, 1);
  const input = inputs[0];
  assert.equal(input.source.sourceIdentifier, "123456789012345");
  assert.equal(input.extractionMethod, FB_LISTING_EXTRACTION_METHOD);
  assert.equal(input.extractionMethod, "fb_direct_input");
  assert.equal(input.rawData.item_id, input.source.sourceIdentifier);
  assert.equal(input.rawData.item_id, "123456789012345");
  assert.equal(input.rawData.source_capture.capture_id, capture.capture_id);
  assert.equal(typeof input.rawData.attributes.raw, "object");
  assert.deepEqual(input.rawData.capture, capture);
  assert.equal(input.rawData.input.facebook_id, "123456789012345");
});

function storedRow(rawData: Record<string, unknown>): Record<string, any> {
  return {
    id: "00000000-0000-4000-a000-0000000000aa", vehicle_id: "00000000-0000-4000-a000-0000000000bb",
    kind: "listing", extraction_method: "fb_direct_input", is_superseded: false, property_id: null,
    subject_type: "vehicle", subject_id: null,
    source_id: "00000000-0000-4000-a000-0000000000cc",
    source_url: "https://www.facebook.com/marketplace/item/123456789012345/",
    source_identifier: "123456789012345",
    ingested_at: "2026-10-12T05:51:00.000000Z", observed_at: "2026-10-12T05:51:00Z",
    confidence_score: 0.45, extraction_metadata: { raw: rawData },
  };
}
const vehicle = { id: "00000000-0000-4000-a000-0000000000bb", is_public: true, deleted_at: null, listing_kind: null };
const source = { id: "00000000-0000-4000-a000-0000000000cc", slug: "facebook_marketplace", supported_observations: ["listing", "sale_result", "media"] };
const goodRaw = () => JSON.parse(JSON.stringify(facebookLedgerEnvelope(body({ capture }), "2026-10-12T05:51:00Z")));

Deno.test("qualification: a stored envelope row qualifies; each broken equality or missing piece fails", () => {
  const q = (p: any, v: any = vehicle, s: any = source) => facebookCaptureQualified(p, v, s, observationClockMicroseconds);
  assert.equal(q(storedRow(goodRaw())), true);

  // The pre-step-3 shapes: capture-suffixed identifier and a {capture, input}-only envelope.
  const suffixed = storedRow(goodRaw());
  suffixed.source_identifier = "123456789012345:00000000-0000-4000-a000-000000000001";
  assert.equal(q(suffixed), false);
  assert.equal(q(storedRow({ capture, input: body() })), false);

  const mismatched = storedRow(goodRaw());
  mismatched.extraction_metadata.raw.item_id = "999";
  assert.equal(q(mismatched), false);

  const noRawAttrs = storedRow(goodRaw());
  delete noRawAttrs.extraction_metadata.raw.attributes.raw;
  assert.equal(q(noRawAttrs), false);

  const wrongMethod = storedRow(goodRaw());
  wrongMethod.extraction_method = "html_parse";
  assert.equal(q(wrongMethod), false);

  const lowConfidence = storedRow(goodRaw());
  lowConfidence.confidence_score = 0.39;
  assert.equal(q(lowConfidence), false);

  const superseded = storedRow(goodRaw());
  superseded.is_superseded = true;
  assert.equal(q(superseded), false);

  const wrongSlug = { ...source, slug: "craigslist" };
  assert.equal(q(storedRow(goodRaw()), vehicle, wrongSlug), false);
});
