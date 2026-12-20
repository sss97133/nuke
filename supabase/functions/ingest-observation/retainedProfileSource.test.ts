import { deriveRetainedInterior } from "./retainedInterior.ts";
const assert = (ok: unknown, msg = "assertion failed") => { if (!ok) throw Error(msg); };
const VID = "22222222-2222-4222-8222-222222222222", SID = "33333333-3333-4333-8333-333333333333",
  PARENT = "11111111-1111-4111-8111-111111111111";
const vehicle = { id: VID, is_public: true, deleted_at: null, listing_kind: "vehicle" };
const cab = { id: SID, slug: "cars-and-bids", base_trust_score: .8, supported_observations: ["listing", "specification"] };
const parent = { id: PARENT, vehicle_id: VID, source_id: SID, kind: "listing", is_superseded: false, property_id: null,
  subject_type: "vehicle", subject_id: null, source_url: "https://carsandbids.com/auctions/9AWo6V6P/2019-chevrolet-corvette-grand-sport-coupe",
  observed_at: "2026-10-18T14:17:41.173Z", ingested_at: "2026-10-18T14:17:41.989732Z", extraction_method: "cab_v2_api",
  confidence_score: .85, structured_data: { color: "Sebring Orange", interior_color: "Jet Black", engine_size: "6.2L V8",
    transmission: "Manual", drivetrain: "Rear-wheel drive", year: 2019, make: "Chevrolet", model: "Corvette", vin: "1G1YX2D78K5105420" } };

Deno.test("profile-admitted source projects its structured fields under its own slug", () => {
  const ext = deriveRetainedInterior(parent, vehicle, cab, "retained_listing_exterior_color_v1", true);
  assert(ext?.source_slug === "cars-and-bids" && ext.structured_data.exterior_color === "Sebring Orange");
  const disp = deriveRetainedInterior(parent, vehicle, cab, "retained_listing_engine_displacement_l_v1", true);
  assert(disp?.structured_data.engine_displacement_l === 6.2 && disp.structured_data.source_value === "6.2L V8");
  const vin = deriveRetainedInterior(parent, vehicle, cab, "retained_listing_vin_v1", true);
  assert(vin?.structured_data.vin === "1G1YX2D78K5105420" && vin.structured_data.identity_resolution_status === "unverified");
});

Deno.test("without Postgres admission the same row stays ineligible", () => {
  assert(deriveRetainedInterior(parent, vehicle, cab, "retained_listing_exterior_color_v1", false) === null);
  assert(deriveRetainedInterior(parent, vehicle, cab, "retained_listing_exterior_color_v1") === null);
});

Deno.test("profile admission never opens description mining, odometer or a custody source", () => {
  assert(deriveRetainedInterior(parent, vehicle, cab, "retained_listing_mileage_miles_v1", true) === null);
  assert(deriveRetainedInterior(parent, vehicle, cab, "retained_listing_engine_family_label_v1", true) === null);
  assert(deriveRetainedInterior({ ...parent, kind: "sale_result" }, vehicle, cab, "retained_listing_exterior_color_v1", true) === null);
  assert(deriveRetainedInterior(parent, vehicle, { ...cab, slug: "bat" }, "retained_listing_exterior_color_v1", true) === null);
  assert(deriveRetainedInterior(parent, { ...vehicle, is_public: false }, cab, "retained_listing_exterior_color_v1", true) === null);
  assert(deriveRetainedInterior({ ...parent, confidence_score: .5 }, vehicle, cab, "retained_listing_exterior_color_v1", true) === null);
});
