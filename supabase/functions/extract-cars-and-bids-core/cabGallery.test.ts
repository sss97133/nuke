import { replayCabGallery } from "../ingest-observation/cabArchiveGallery.ts";
import { saveCabGallery } from "./cabGallery.ts";
import { cabPhotoKey, parseCabDepth, repeatedSlotAlbum } from "./cabPage.ts";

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

const obsId = "22222222-3333-4444-5555-666666666666";
const snapshotId = "11111111-2222-3333-4444-555555555555";
async function archived() {
  const memory = store();
  const id = "AbCd1234";
  const vin = "TESTCAR1234567890";
  const file = (i: number) => "a".repeat(40) + "/photos/set00001-" + i + ".jpg";
  const photo = (n: number) => "https://media.carsandbids.com/cdn-cgi/image/width=2080,quality=80/" + file(n);
  const pictures = Array.from({ length: 305 }, (_, i) => ({ id: i, link: file(i) + "?t=5" }));
  const photos = {
    base_url: "media.carsandbids.com", exterior: pictures.slice(0, 100), interior: pictures.slice(100, 300),
    mechanical: pictures.slice(300, 303), docs: [pictures[303]], other: [pictures[304]],
  };
  const detail = { id, status: "sold", listing: { vin, photos } };
  const snap = { listing_url: listing, id: snapshotId, html: "", html_sha256: "",
    metadata: { auction_id: id, photos_count: pictures.length, extractor: "cab-api-sync:v2" } };
  const sign = async () => {
    snap.html = `<!-- cab-v2-api-json:${id} class="bid-bar ended" -->\n<script id="cab-v2-json" type="application/json">` +
      JSON.stringify({ detail }) + "</script>";
    const hash = new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(snap.html)));
    snap.html_sha256 = Array.from(hash, b => b.toString(16).padStart(2, "0")).join("");
  };
  await sign();
  const records = {
    listing_page_snapshots: [snap],
    observation_sources: [{ id: "source" }],
    vehicle_observations: [{ id: obsId, source_id: "source", source_url: listing, vehicle_id: "vehicle", source_identifier: id, cab_id: id }],
    auction_events: [{ vehicle_id: "vehicle", source_listing_id: id, outcome: "sold" }],
    vehicle_events: [{ vehicle_id: "vehicle", source_url: listing, event_status: "sold" }],
    vehicles: [{ vin, listing_kind: "vehicle", is_public: true }],
  };
  for (let i = 0; i < 300; i++) memory.add(photo(i), listing);
  const db = { from(table: string) {
    if (table === "vehicle_images") return memory.db.from(table);
    const q: any = { select: () => q, eq: () => q, in: () => q, limit: () => ({ data: records[table as keyof typeof records] }) };
    return q;
  } };
  return { ...memory, db, records, snap, detail, sign };
}

Deno.test("verified retained archive preview, append only the mechanical tail, rerun unchanged", async () => {
  const { db, rows } = await archived();
  const preview = await replayCabGallery(db, snapshotId, obsId, false);
  equal([preview.archived, preview.eligible, preview.landed, preview.inserted, rows.length], [305, 303, 300, 0, 300]);
  const receipt = await replayCabGallery(db, snapshotId, obsId, true);
  equal([receipt.success, receipt.inserted, receipt.landed], [true, 3, 303]);
  equal(rows[300].exif_data.source_observation_id, obsId);
  equal(rows.slice(300).map(r => [r.exif_data.category, r.exif_data.photo_id, r.exif_data.snapshot_id]),
    [300, 301, 302].map(n => ["mechanical", n, snapshotId]));
  equal((await replayCabGallery(db, snapshotId, obsId, true)).inserted, 0);
});

Deno.test("refuse damaged, mismatched, misattributed and restricted archive replays", async () => {
  for (const change of [
    (s: Case) => { s.records.vehicle_observations.length = 0; },
    (s: Case) => { s.records.vehicle_observations[0].vehicle_id = "other"; },
    (s: Case) => { s.records.vehicle_observations[0].source_id = "other"; },
    (s: Case) => { s.records.vehicle_observations[0].cab_id = "abcd1234"; },
    (s: Case) => { s.snap.html += " "; },
    (s: Case) => { s.snap.metadata.auction_id = "abcd1234"; },
    (s: Case) => { s.records.vehicles[0].is_public = false; },
    (s: Case) => { s.records.vehicles[0].vin = "DIFFERENT"; },
    (s: Case) => { s.records.vehicle_events[0].source_url = earlier; },
    (s: Case) => { s.records.auction_events[0].source_listing_id = "abcd1234"; },
    (s: Case) => { s.records.auction_events.push(s.records.auction_events[0]); },
    (s: Case) => { s.records.vehicle_events[0].event_status = "reserve_not_met"; },
    (s: Case) => { s.rows[12].superseded_by = "withdrawn"; },
    (s: Case) => { s.rows[299].listing = earlier; },
    async (s: Case) => { s.detail.listing.photos.mechanical[0].link = "../wrong.jpg"; await s.sign(); },
    async (s: Case) => { s.detail.listing.photos.docs[0] = s.detail.listing.photos.interior[0]; await s.sign(); },
  ]) {
    const s = await archived();
    await change(s);
    const result = await replayCabGallery(s.db, snapshotId, obsId, true).catch(() => ({ success: false }));
    equal([result.success, s.rows.length, s.batches.length], [false, 300, 0]);
  }
});
type Case = Awaited<ReturnType<typeof archived>>;

Deno.test("verified gallery accepts the two native edit suffixes and preserves the exact path", async () => {
  const s = await archived();
  const links = s.detail.listing.photos.mechanical;
  for (const [i, suffix] of ["-(edit)", "-(edit)-uSfyeEQV5J"].entries()) {
    links[i].link = links[i].link.replace(".jpg", suffix + ".jpg");
  }
  await s.sign();
  const receipt = await replayCabGallery(s.db, snapshotId, obsId, true);
  equal(receipt.inserted, 3);
  equal(s.rows[300].image_url.endsWith("-(edit).jpg"), true);
  equal(s.rows[301].image_url.endsWith("-(edit)-uSfyeEQV5J.jpg"), true);
  const bad = await archived();
  bad.detail.listing.photos.mechanical[0].link = "a".repeat(40) + "/photos/abc-(edit)/../photo.jpg";
  await bad.sign();
  const refused = await replayCabGallery(bad.db, snapshotId, obsId, true).then(() => false, () => true);
  equal([refused,bad.batches.length], [true,0]);
});

Deno.test("after a repeat event exists a changed gallery is read only", async () => {
  const { db, add, batches } = store();
  add(image(1), listing);
  equal(await saveCabGallery(db, "vehicle", listing, [image(1), image(2)], 2, undefined, true),
    { inserted: 0, landed: 1, error: null });
  equal(batches, []);
});

Deno.test("duplicate slots preserve the ordered distinct album with all nine anchors and no cross-lot or withdrawn link", async () => {
  const tag = (n: number) => '<img src="' + image(n, 100) + '">';
  const numbers = [1,2,3,4,5,6,7,8,9,10,7,11,8];
  const preview = '<div class="gallery-preview">' + numbers.slice(0, 9).map(tag).join("") + '</div>All Photos (13)';
  const strip = '<div class="gallery-thumbs">' + numbers.map((n, i) =>
    '<button aria-label="View image ' + (i+1) + '">' + tag(n) + '</button>').join("") + '</div>';
  const album = repeatedSlotAlbum(preview + strip, "AbCd1234")!;
  equal([album.slots, album.photos.length, album.anchors.size], [13, 11, 9]);
  for (const bad of [preview.replace(tag(1), tag(2)) + strip, preview + strip.replace("image 11", "image 9"),
    preview + strip.replace(tag(7), tag(7).replace("width=100", "width=200")),
    preview + strip + '<a href="https://carsandbids.com/auctions/elsewhere/1990-car">' + tag(8) + '</a>']) {
    equal(repeatedSlotAlbum(bad, "AbCd1234"), null);
  }
  const { db, rows, add } = store();
  const proof = { source_observation_id: "obs", snapshot_id: "page", html_sha256: "a".repeat(64), preview: false,
    domAnchors: album.anchors, byUrl: new Map(album.photos.map(u => [u, { category: "gallery", photo_id: null }])) };
  const save = () => saveCabGallery(db, "vehicle", listing, album.photos, album.slots, proof);
  for (let n = 1; n <= 8; n++) add(image(n), listing);
  equal(Boolean((await save()).error), true);
  add(image(9), listing);
  proof.preview = true;
  equal(await save(), { inserted: 0, landed: 9, error: null });
  proof.preview = false;
  equal(await save(), { inserted: 2, landed: 11, error: null });
  equal(await save(), { inserted: 0, landed: 11, error: null });
  equal([rows.length, rows[10].exif_data.snapshot_id, cabPhotoKey(rows[10].image_url)], [11, "page", cabPhotoKey(image(11))]);
  rows[9].is_superseded = true;
  equal(Boolean((await save()).error), true);
  equal(rows.length, 11);
});

const admitted = { eligible: true, is_duplicate: false, is_superseded: false, is_approved: true, redaction_level: "none" };
Deno.test("two verified galleries can share an image but each keeps its source and order", async () => {
  const { db, rows, add, batches } = store();
  add(image(2), earlier, admitted);
  const old = structuredClone(rows[0]);
  const photos = [image(1), image(2)];
  const counterpart = { url: earlier, photos: [image(2), image(3)] };
  const check = await saveCabGallery(db, "vehicle", listing, photos, 2, undefined, true, { counterpart });
  equal(check.shared, [{ image_id: old.id, url: image(2), sequence: 2, counterpart_sequence: 1 }]);
  equal(batches, []);
  const pinned = { counterpart, expected: check.shared };
  const saved = await saveCabGallery(db, "vehicle", listing, photos, 2, undefined, false, pinned);
  equal(saved, { inserted: 1, landed: 2, error: null });
  equal(rows[0], old);
  equal(rows[1].image_url, image(1));
  equal(rows[1].listing, listing);
  equal(batches, [1]);
  Object.assign(rows[1], admitted);
  const replay = await saveCabGallery(db, "vehicle", listing, photos, 2, undefined, true, pinned);
  equal([replay.inserted, replay.landed, replay.shared, replay.error], [0, 2, check.shared, null]);
  equal(batches, [1]);
  // One gallery alone still cannot claim the other's photo.
  equal((await saveCabGallery(db, "vehicle", listing, photos, 2, undefined, true)).landed, 1);
});

Deno.test("refuse missing, withdrawn, foreign, ambiguous or changed photo references before a new link", async () => {
  const photos = [image(1), image(2)];
  const counterpart = { url: earlier, photos: [image(2)] };
  for (const change of [{ eligible: false }, { is_superseded: true }, { superseded_by: "other" },
    { is_duplicate: true }, { is_approved: false }, { redaction_level: "hidden" }, { image_url: image(2, 542) },
    { listing }, { imported: "other" }, { discovery: "other" }, { listing: null, discovery: null }]) {
    const { db, batches, add } = store();
    add(image(2), earlier, { ...admitted, ...change });
    const check = await saveCabGallery(db, "vehicle", listing, photos, 2, undefined, true, { counterpart });
    if (!check.error) throw Error("unsafe overlap");
    equal(batches, []);
  }
  const { db, rows, add, batches } = store();
  if (!(await saveCabGallery(db, "vehicle", listing, photos, 2, undefined, true, { counterpart })).error) throw Error("missing image");
  add(image(2), earlier, admitted);
  const check = await saveCabGallery(db, "vehicle", listing, photos, 2, undefined, true, { counterpart });
  if (!check.shared?.length) throw Error("test evidence");
  const pinned = { counterpart, expected: check.shared };
  for (const invalid of [{ counterpart: null }, { counterpart: { url: listing, photos } },
    { counterpart: { url: earlier, photos: [image(3)] } }, { counterpart, expected: [] }]) {
    if (!(await saveCabGallery(db, "vehicle", listing, photos, 2, undefined, false, invalid)).error) throw Error("unverified write");
  }
  rows[0].id = 2;
  if (!(await saveCabGallery(db, "vehicle", listing, photos, 2, undefined, false, pinned)).error) throw Error("stale receipt");
  add(image(2), earlier, admitted);
  if (!(await saveCabGallery(db, "vehicle", listing, photos, 2, undefined, true, pinned)).error) throw Error("ambiguous image");
  equal(batches, []);
});

Deno.test("a cited identical gallery uses the original row, even when both encodings remain", async () => {
  const photos = [image(1), image(2)];
  const counterpart = { url: earlier, photos, citedSerial: true };
  const alternate = (n: number) => image(n).replace("quality=70", "quality=80");
  const { db, rows, add, batches } = store();
  add(alternate(1), earlier, admitted);
  add(image(1), earlier, admitted);
  add(image(2), earlier, admitted);
  add(alternate(2), earlier, admitted);
  const check = () => saveCabGallery(db, "vehicle", listing, photos, 2, undefined, true, { counterpart });
  const result = await check();
  equal(result.shared?.map(r => [r.image_id, r.url, r.sequence]), [[2, image(1), 1], [3, image(2), 2]]);
  equal(await saveCabGallery(db, "vehicle", listing, photos, 2, undefined, false,
    { counterpart, expected: result.shared }), { inserted: 0, landed: 2, error: null });
  const saved = rows.slice();
  for (const patch of [{ image_url: alternate(2) }, { is_superseded: true }, { is_duplicate: true }, { eligible: false },
    { listing }, { imported: "other" }, { image_url: image(1, 542) }]) {
    rows[0] = { ...saved[0], ...patch };
    if (!(await check()).error) throw Error("unsafe alternative");
  }
  rows[0] = saved[0];
  for (const i of [1, 3]) {
    rows.splice(i, 1);
    if (!(await check()).error) throw Error("missing encoding");
    rows.splice(i, 0, saved[i]);
  }
  if (!(await saveCabGallery(db, "vehicle", listing, photos, 2, undefined, true,
    { counterpart: { url: earlier, photos } })).error) throw Error("uncited rendition");
  equal(batches, []);
});
