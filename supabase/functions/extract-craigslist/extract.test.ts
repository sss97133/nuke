// Run: deno test --allow-read=supabase/functions/extract-craigslist/fixtures supabase/functions/extract-craigslist/extract.test.ts
// What extract-craigslist returns for a page, and the import_queue row it would write.
import { buildQueueRow, extractFromHtml } from "./extract.ts";

function equal(actual: unknown, expected: unknown, note = "") {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) {
    throw new Error(`${note} expected ${JSON.stringify(expected)}, received ${JSON.stringify(actual)}`);
  }
}
function assert(condition: unknown, message: string): asserts condition {
  if (!condition) throw new Error(message);
}
const page = (name: string) => Deno.readTextFileSync(new URL(`./fixtures/${name}`, import.meta.url));
const URL1 = "https://www.craigslist.org/view/d/sample-vehicle/FixtureToken000001";

Deno.test("the listing: what was already read is still read, from the same page", () => {
  const x = extractFromHtml(page("classic-vin-manual-truck.html"), URL1);
  equal(
    [x.url, x.title, x.year, x.make, x.model, x.price, x.location, x.mileage],
    [URL1, "SAMPLE VEHICLE", 1975, "Chevy", "k10 4x4", 1234, "Sampletown", 96213],
  );
  equal(
    [x.exterior_color, x.transmission, x.drivetrain, x.fuel_type, x.cylinders, x.body_style, x.condition, x.title_status],
    ["silver", "manual", "4wd", "gas", "8 cylinders", "truck", "good", "clean"],
  );
  equal(x.image_urls.length, 2);
  assert((x.description ?? "").startsWith("SAMPLE POSTING TEXT."), "description");
});

Deno.test("the price keeps the currency its own offer states, and no other", () => {
  const html = page("classic-vin-manual-truck.html");
  const read = (h: string) => { const x = extractFromHtml(h, URL1); return [x.price, x.price_currency]; };
  equal(read(html), [1234, "USD"]);
  equal(read(html.replace('"priceCurrency":"USD"', '"priceCurrency":"CAD"')), [1234, "CAD"]);
  for (const other of ['"priceCurrency":"$"', '"priceCurrency":"usd"', '"priceCurrency":null', '"x":1']) {
    equal(read(html.replace('"priceCurrency":"USD"', other)), [1234, null], other);
  }
  // no amount, no currency
  equal(read(html.replace(/"price":"?[\d.]+"?/, '"price":""')), [null, null]);
});

Deno.test("the description is the posting text without tags or the QR block, and no tag fragment survives", () => {
  const html = page("classic-vin-manual-truck.html").replace(
    "SAMPLE POSTING TEXT.",
    "SAMPLE POSTING TEXT. <scr<script>ipt>alert(1)</scr</script>ipt> line one<br>line two",
  );
  const d = extractFromHtml(html, URL1).description ?? "";
  assert(!d.includes("<"), `no < in the description: ${d}`);
  assert(!d.includes("QR Code Link"), "the QR block is gone");
  assert(d.includes("line one") && d.includes("line two"), "the text is kept");
});

Deno.test("the listing now carries the VIN, the post id, both clocks and the whole block", () => {
  const x = extractFromHtml(page("classic-vin-manual-truck.html"), URL1);
  equal([x.vin, x.post_id, x.posted_at, x.updated_at], ["CKY145Z123456", "7000000001", "2026-01-02T11:04:05.000Z", "2026-01-03T12:05:06.000Z"]);
  equal(x.attributes.vin_raw, "CKY145Z123456");
  equal(x.attributes.raw["auto_miles"], "96,213");
});

Deno.test("a VIN the rules do not accept is not on the listing; the seller's text still is", () => {
  const bad = page("modern-vin-17-full-block.html").replace("1B7KF23D3WJ123456", "1B7KF23D4WJ123456");
  const x = extractFromHtml(bad, URL1);
  equal([x.vin, x.attributes.vin, x.attributes.vin_raw, x.attributes.vin_rejected], [null, null, "1B7KF23D4WJ123456", "check_digit_failed"]);
});

Deno.test("the 10,000,000 odometer is no longer written as mileage", () => {
  const x = extractFromHtml(page("odometer-placeholder-ten-million.html"), URL1);
  equal([x.mileage, x.attributes.odometer_raw], [null, "10,000,000"]);
});

Deno.test("an odometer box filled in thousands takes the miles the text states", () => {
  const read = (box: string, text: string) => {
    const x = extractFromHtml(page("classic-vin-manual-truck.html").replace("96,213", box).replace("SAMPLE POSTING TEXT.", text), URL1);
    return [x.mileage, x.attributes.odometer, x.attributes.odometer_raw];
  };
  equal(read("178", "7.3l diesel with 178k miles. Runs"), [178000, 178, "178"]);
  equal(read("175", "2wd auto v6<br>175K original miles<br>Clean title"), [175000, 175, "175"]);
  equal(read("160", "Only 160,412 miles."), [160412, 160, "160"]);
  // a car that has the box's miles, another number, or no miles in the text keeps the box
  equal(read("178", "178 miles since the rebuild, body has 178k miles")[0], 178);
  equal(read("25", "Asking $25k, 80k miles on the engine")[0], 25);
  equal(read("78", "178k miles")[0], 78);
  equal(read("500", "Barely driven")[0], 500);
  equal(read("96,213", "96k miles")[0], 96213);
});

Deno.test("an odometer box is kilometres only when the text gives its number in kilometres", () => {
  const read = (box: string, text: string) => {
    const x = extractFromHtml(page("classic-vin-manual-truck.html").replace("96,213", box).replace("SAMPLE POSTING TEXT.", text), URL1);
    return [x.mileage, x.attributes.odometer];
  };
  equal(read("301000", "It has 301,000 km on it. Which is about 180,000 miles."), [187033, 301000]);
  equal(read("17000", "low mileage only 17000 kilometers original"), [10563, 17000]);
  equal(read("60000", "Car has 60K KM."), [37282, 60000]);
  equal(read("301", "301k kms, diesel"), [187033, 301]);
  // miles for the same number, another number in kilometres, a speed, a range, or no unit: the box stays as miles
  equal(read("60000", "60k miles, not 60k km")[0], 60000);
  equal(read("84000", "135,000 km (about 84k miles)")[0], 84000);
  equal(read("84000", "135,000 km")[0], 84000);
  equal(read("200", "does 200 km/h, 200 km range")[0], 200);
  equal(read("96,213", "Runs well")[0], 96213);
});

// ---- the queue payload ---------------------------------------------------------------------------------------

Deno.test("the queue row's raw_data carries the attribute block, the post id and the clocks", () => {
  const row = buildQueueRow(extractFromHtml(page("classic-vin-manual-truck.html"), URL1)) as any;
  equal([row.listing_url, row.listing_title, row.listing_price, row.listing_year, row.listing_make, row.listing_model, row.status, row.extractor_version],
    [URL1, "SAMPLE VEHICLE", 1234, 1975, "Chevy", "k10 4x4", "pending", "extract-craigslist-v2"]);
  const raw = row.raw_data;
  equal([raw.post_id, raw.posted_at, raw.updated_at], ["7000000001", "2026-01-02T11:04:05.000Z", "2026-01-03T12:05:06.000Z"]);
  const a = raw.attributes;
  equal(
    [a.vin, a.odometer, a.title_status, a.condition, a.transmission, a.drive, a.fuel, a.cylinders, a.paint_color, a.type],
    ["CKY145Z123456", 96213, "clean", "good", "manual", "4wd", "gas", "8 cylinders", "silver", "truck"],
  );
  equal(Object.keys(a.raw).length, 12);
});

Deno.test("the queue row keeps every key it had before", () => {
  const raw = (buildQueueRow(extractFromHtml(page("classic-vin-manual-truck.html"), URL1)) as any).raw_data;
  for (const k of ["mileage", "location", "exterior_color", "transmission", "drivetrain", "fuel_type", "cylinders", "body_style", "condition", "title_status", "description", "image_urls", "posted_at"]) {
    assert(k in raw, `raw_data.${k}`);
  }
  equal([raw.mileage, raw.location, raw.exterior_color, raw.drivetrain, raw.fuel_type], [96213, "Sampletown", "silver", "4wd", "gas"]);
});

Deno.test("a post with no VIN still has the attributes object, with the VIN null", () => {
  const raw = (buildQueueRow(extractFromHtml(page("no-vin-diesel-fair.html"), URL1)) as any).raw_data;
  equal([raw.attributes.vin, raw.attributes.vin_raw, raw.attributes.vin_rejected], [null, null, null]);
  equal(raw.attributes.odometer, 219500);
});

Deno.test("a page with no attribute block still produces an attributes object, all null, so absence is recorded", () => {
  const html = page("classic-vin-manual-truck.html").replace(/<div class="attrgroup">[\s\S]*?<section id="postingbody">/, '<section id="postingbody">');
  const raw = (buildQueueRow(extractFromHtml(html, URL1)) as any).raw_data;
  equal(raw.attributes.raw, {});
  equal([raw.attributes.vin, raw.attributes.odometer, raw.attributes.title_status], [null, null, null]);
});

Deno.test("the queue row is plain JSON", () => {
  const row = buildQueueRow(extractFromHtml(page("modern-vin-17-full-block.html"), URL1));
  equal(JSON.parse(JSON.stringify(row)), row);
});

Deno.test("a post with no asking price still has its title and place (no Product JSON-LD on the page)", () => {
  const html = `<meta name="geo.placename" content="Mission"><span class="postingtitletext"><span id="titletextonly">Jeep 1994</span><span> (Mission)</span></span>
<section id="postingbody">Jeep 4x4 title limpio</section>`;
  const d = extractFromHtml(html, "https://www.craigslist.org/view/d/mission-jeep/1W8xkJukDjkMrHYxucmGEH");
  if (d.title !== "Jeep 1994") throw new Error(`title ${d.title}`);
  if (d.location !== "Mission") throw new Error(`location ${d.location}`);
  if (d.price !== null) throw new Error("no price was offered");
});

function titlePage(): string {
  return page("classic-vin-manual-truck.html")
    .replace(/<script type="application\/ld\+json" id="ld_posting_data"[\s\S]*?<\/script>/, "")
    .replace("</head>", '<meta name="geo.region" content="US-NV"></head>');
}

Deno.test("read the asking price beside the title when the US post has no Product block", () => {
  const html = titlePage();
  const extracted = extractFromHtml(html, URL1);
  equal([extracted.price, buildQueueRow(extracted).listing_price, extracted.post_id], [1234, 1234, "7000000001"]);
  equal(extractFromHtml(html.replace("$1,234", "$875"), URL1).price, 875);
  equal(extractFromHtml(html.replace("$1,234", "$12345"), URL1).price, 12345);
  // A Product block remains authoritative even if the visible text differs.
  equal(extractFromHtml(page("classic-vin-manual-truck.html").replace("$1,234", "$495"), URL1).price, 1234);
});

Deno.test("a different post, an ambiguous header or a dollar amount outside it supplies no fallback", () => {
  const html = titlePage();
  const heading = html.match(/<h1 class="postingtitle">[\s\S]*?<\/h1>/)![0];
  const noPrice = html.replace(' - <span class="price">$1,234</span>', "");
  equal(extractFromHtml(html, URL1 + "Other").price, null);
  const spoof = URL1.replace("www.craigslist.org", "www.craigslist.org.invalid");
  equal(extractFromHtml(html.replaceAll(URL1, spoof), spoof).price, null);
  for (const [label, modified] of [
    ["no canonical", html.replace('rel="canonical"', 'rel="other"')],
    ["other region", html.replace("US-NV", "CA-ON")],
    ["missing id", html.replace("post id:", "ref:")],
    ["malformed data", html.replace("</head>", '<script type="application/ld+json" id="ld_posting_data">{</script></head>')],
    ["two headings", html.replace(heading, heading + heading)],
    ["two prices", html.replace("$1,234", '$1,234</span><span class="price">$2,500')],
    ["only body", html.replace(heading, "").replace("SAMPLE POSTING TEXT.", heading)],
    ["comment", html.replace(heading, "<!--" + heading + "-->")],
    ["script", html.replace(heading, "<script>" + heading + "</script>")],
    ["template", html.replace(heading, "<template>" + heading + "</template>")],
    ["split amount", html.replace("$1,234", "$1,<!-- omitted -->234")],
    ["unclosed comment", html.replace(heading, "<!--" + heading)],
    ["unclosed template", html.replace(heading, "<template>" + heading)],
    ["other amount", noPrice.replace("SAMPLE POSTING TEXT.", 'Paid <span class="price">$4,500</span> last year.')],
    ["title text", noPrice.replace('id="titletextonly">', 'id="titletextonly">$400 ')],
  ]) equal(extractFromHtml(modified, URL1).price, null, label);
  for (const value of ["$0", "free", "1,234", "$01", "$1,2", "$4,000/mo", "$12.50", "$3–5k", "$999,999,999,999", "CAD $500"]) {
    equal(extractFromHtml(html.replace("$1,234", value), URL1).price, null, value);
  }
});

import { extractGallery, fullSizeImageUrl, imageKey } from "./extract.ts";

Deno.test("the gallery is the page's whole image list, in order, at full size, one entry per photo", () => {
  const html = `<script> var imgList = [{"imgid":"3:a1","shortid":"a1","thumb":"https://images.craigslist.org/00a_a1_0CI0t2_50x50c.jpg","url":"https://images.craigslist.org/00a_a1_0CI0t2_600x450.jpg"},` +
    `{"url":"https://images.craigslist.org/00b_b2_0CI0t2_600x450.jpg"},{"url":"https://images.craigslist.org/00c_c3_0CI0t2_600x450.jpg"}];</script>`;
  const g = extractGallery(html, ["https://images.craigslist.org/00a_a1_0CI0t2_600x450.jpg"]);
  equal(g, [
    "https://images.craigslist.org/00a_a1_0CI0t2_1200x900.jpg",
    "https://images.craigslist.org/00b_b2_0CI0t2_1200x900.jpg",
    "https://images.craigslist.org/00c_c3_0CI0t2_1200x900.jpg",
  ]);
});

Deno.test("with no image list the JSON-LD images are used, also at full size; two sizes of one photo share a key", () => {
  equal(extractGallery("<html></html>", ["https://images.craigslist.org/00a_a1_0CI0t2_600x450.jpg"]), ["https://images.craigslist.org/00a_a1_0CI0t2_1200x900.jpg"]);
  equal(imageKey("https://images.craigslist.org/00a_a1_0CI0t2_600x450.jpg"), imageKey("https://images.craigslist.org/00a_a1_0CI0t2_1200x900.jpg"));
  equal(fullSizeImageUrl("https://images.craigslist.org/00a_a1_0CI0t2_50x50c.jpg"), "https://images.craigslist.org/00a_a1_0CI0t2_1200x900.jpg");
});

Deno.test("a body keeps its line breaks and is not cut at 5000 characters", () => {
  const body = "Line one.<br>Line two.<br><br><br><br>Line three " + "x".repeat(6000);
  const x = extractFromHtml(`<section id="postingbody">${body}</section>`, URL1);
  assert((x.description ?? "").startsWith("Line one.\nLine two.\n\nLine three"), "breaks kept, runs of blank lines folded");
  assert((x.description ?? "").length > 6000, "not cut at 5000");
});
