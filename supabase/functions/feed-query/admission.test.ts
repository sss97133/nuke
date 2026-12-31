import { admitCards } from "./admission.ts";

const photo = "https://example.com/hero.jpg";
const candidate = {
  vehicle_id: "car", display_price: null, discovery_source: "bringatrailer",
  primary_image_url: "https://bringatrailer.com/wp-content/uploads/live.jpg", sale_status: "auction_live",
};
const vehicle = {
  id: "car", is_public: true, deleted_at: null, listing_kind: "vehicle", image_count: 1,
  primary_image_url: candidate.primary_image_url, listing_url: "https://bringatrailer.com/listing/current/",
  sale_status: "auction_live",
};
const cover = { vehicle_id: "car", image_url: photo, medium_url: null, thumbnail_url: null };

function equal(actual: unknown, expected: unknown) {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) throw new Error(JSON.stringify({ actual, expected }));
}

Deno.test("admit by current public vehicle identity, independent of price or cached cover", () => {
  const priced = { ...candidate, display_price: 34000 };
  for (const change of [{ is_public: false }, { is_public: null }, { deleted_at: "2026-12-01" },
    { listing_kind: "non_vehicle_item" }, { id: "other" }]) {
    equal(admitCards([priced], [{ ...vehicle, ...change }], [cover], false), []);
  }
  equal(admitCards([priced], [], [cover], false), []);
});

Deno.test("keep the approved image with its vehicle and retain candidate order", () => {
  const next = { ...candidate, vehicle_id: "b" };
  const b = { ...cover, vehicle_id: "b", medium_url: "https://example.com/medium.jpg" };
  equal(admitCards([candidate, next], [{ ...vehicle, id: "b" }, vehicle], [b, cover], true),
    [{ ...candidate, primary_image_url: photo }, { ...next, primary_image_url: b.medium_url }]);
  equal(admitCards([candidate], [vehicle], [b], true), []);
  equal(admitCards([candidate], [vehicle], [{ ...cover, image_url: "javascript:alert(1)" }], true), []);
});

Deno.test("a stale cached cover is not a photo, but a price can stand alone on an explicit all-records read", () => {
  const priced = { ...candidate, display_price: 19000 };
  equal(admitCards([candidate], [vehicle], [], false), []);
  equal(admitCards([priced], [vehicle], [], true), []);
  equal(admitCards([priced], [vehicle], [], false), [{ ...priced, primary_image_url: null }]);
});

Deno.test("preserve an unchanged live listing cover before gallery ingestion only", () => {
  const listing = { ...vehicle, image_count: 0 };
  equal(admitCards([candidate], [listing], [], true), [candidate]);
  for (const change of [{ image_count: 1 }, { image_count: null }, { sale_status: "sold" },
    { primary_image_url: photo }, { listing_url: "https://bringatrailer.com.example.org/listing/a" }]) {
    equal(admitCards([candidate], [{ ...listing, ...change }], [], true), []);
  }
});
