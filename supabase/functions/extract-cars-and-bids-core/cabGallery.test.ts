import { saveCabGallery } from "./cabGallery.ts";
import { parseCabDepth } from "./cabPage.ts";

const listing = "https://carsandbids.com/auctions/AbCd1234/1999-car";
const earlier = "https://carsandbids.com/auctions/abcd1234/earlier-car";
const image = (n: number, width = 2080) =>
  `https://media.carsandbids.com/cdn-cgi/image/width=${width},quality=70/h/photos/set00001-${n}.jpg`;

function equal(actual: unknown, expected: unknown) {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) {
    throw new Error(`${JSON.stringify(actual)} != ${JSON.stringify(expected)}`);
  }
}

// No update or delete method. Existing testimony is immutable to a gallery replay.
function store() {
  const rows: any[] = [];
  const batches: number[] = [];
  const faults = { read: false, writeAt: 0, missingReceipt: false };
  function add(url: string, source: string | null, overrides = {}) {
    rows.push({
      id: rows.length + 1, image_url: url, position: rows.length,
      imported: "cars_and_bids", listing: source, discovery: source, ...overrides,
    });
  }
  const db = {
    from(table: string) {
      equal(table, "vehicle_images");
      let after = 0, limit = 0;
      let insert: any[] | undefined;
      const query: any = {
        eq: (column: string, value: string) => {
          equal([column, value], ["vehicle_id", "vehicle"]);
          return query;
        },
        order: () => query,
        gt: (_column: string, n: number) => { after = n; return query; },
        limit: (n: number) => { limit = n; return query; },
        range: (a: number, b: number) => ({ data: rows.slice(a, b + 1), error: null }),
        insert: (batch: any[]) => { insert = batch; return query; },
        select: () => query,
        then: (resolve: (v: unknown) => void) => {
          if (!insert) return resolve(faults.read
            ? { error: { message: "inventory unavailable" } }
            : { data: rows.filter((r) => r.id > after).slice(0, limit), error: null });
          batches.push(insert.length);
          if (faults.writeAt === batches.length) return resolve({ error: { message: "batch failed" } });
          for (const row of insert) add(row.image_url, row.exif_data.source_url, row);
          resolve({ data: faults.missingReceipt ? null : rows.slice(-insert.length), error: null });
        },
      };
      return query;
    },
  };
  return { db, rows, batches, add, faults };
}

Deno.test("preserve earlier, unlinked, withdrawn and mixed-source photos without crediting them to this lot", async () => {
  const { db, rows, add } = store();
  add(image(1, 542), earlier);
  add(image(2), null);
  add(image(3), listing, { is_superseded: true });
  add(image(4), listing, { discovery: earlier });
  add(image(5), listing.replace("1999-car", "old-slug") + "/");
  add(image(6), earlier); // Only the earlier sale showed this photo.
  const before = structuredClone(rows);
  const input = [1, 2, 3, 4, 5, 7].map((n) => image(n));
  const result = await saveCabGallery(db, "vehicle", listing, input, 6);
  equal(result, { inserted: 1, landed: 2, error: null });
  equal(rows.slice(0, before.length), before);
  equal(rows.at(-1).exif_data, {
    source_url: listing, discovery_url: listing, imported_from: "cars_and_bids", photos_on_page: 6, photos_claimed: 6,
  });
  equal(rows.at(-1).is_primary, false);
  equal(rows.at(-1).ai_processing_status, "skipped");
  equal(rows.at(-1).ai_scan_metadata.image_intake.mode, "source_link_only");
  equal(rows.at(-1).ai_scan_metadata.image_intake.analysis_requested, false);
});

Deno.test("page past 1,000 held photos and insert all 351 new keys exactly once in order", async () => {
  const { db, rows, batches, add } = store();
  for (let i = 0; i < 1000; i++) add(image(i), earlier);
  add(image(1000, 542), listing, { display_order: 1999 });
  const urls = Array.from({ length: 352 }, (_, i) => image(i + 1000));
  urls.push(image(1001, 767) + "?t=2", image(1001));
  equal(await saveCabGallery(db, "vehicle", listing, urls, 352), { inserted: 351, landed: 352, error: null });
  equal(batches, [100, 100, 100, 51]);
  equal(rows.length, 1352);
  equal(rows.at(-1).display_order, 2350);
  equal(rows.at(-1).image_url, image(1351));
  equal(await saveCabGallery(db, "vehicle", listing, urls, 352), { inserted: 0, landed: 352, error: null });
  equal(batches.length, 4);
});

Deno.test("partial writes expose confirmed counts, replay resumes without duplicate images or primary", async () => {
  const { db, rows, faults } = store();
  const urls = Array.from({ length: 225 }, (_, i) => image(i));
  faults.writeAt = 2;
  equal(await saveCabGallery(db, "vehicle", listing, urls, 225), { inserted: 100, landed: 100, error: "batch failed" });
  equal(await saveCabGallery(db, "vehicle", listing, urls, 225), { inserted: 125, landed: 225, error: null });
  equal(rows.length, 225);
  equal(rows.filter((r) => r.is_primary).length, 1);
});

Deno.test("read failures and absent receipts never become an inferred success", async () => {
  const { db, rows, faults } = store();
  faults.read = true;
  equal(await saveCabGallery(db, "vehicle", listing, [image(1)], 1), { inserted: 0, landed: 0, error: "inventory unavailable" });
  equal(rows.length, 0);
  faults.read = false;
  faults.missingReceipt = true;
  const result = await saveCabGallery(db, "vehicle", listing, [image(1)], 1);
  equal([result.inserted, result.landed, !!result.error], [0, 0, true]);
});

Deno.test("case-sensitive auction IDs keep another sale's linked thumbnail out of the gallery", () => {
  const html = `<div class="gallery-preview"><img src="${image(0)}"><a href="${earlier}"><img src="${image(1)}"></a></div>`;
  equal(parseCabDepth(html, new Date(), "AbCd1234").photos, [image(0)]);
});
