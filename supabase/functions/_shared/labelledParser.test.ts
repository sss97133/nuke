import { assertEquals, assertThrows } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { dealerListing, dealerParserVersion, dealerSpecies, parseDealerListing } from "./dealerParser.ts";
import { modelAfterMake } from "./labelledParser.ts";

/**
 * Order, labels and values as the live pages showed them in a browser on 2027-01-01; the tags around them are synthetic.
 * The other cars are there because every one of these pages shows some, and none of them is about this car.
 */
export const fourbieUrl = "https://fourbieexchange.com/listing/1973-chevrolet-k20-cheyenne";
export const fourbie = (o: { heading?: string; rows?: [string, string][]; price?: string | null; sold?: boolean; form?: boolean; canonical?: string } = {}) => {
  const h = o.heading ?? "1973 Chevrolet K20 Cheyenne";
  return `<!doctype html><html><head><title>${h} for sale in Brookings, SD - Fourbie Exchange</title><meta property="og:image" content="https://fourbieexchange.com/media/k20-1.jpg">
<link rel="canonical" href="${o.canonical ?? "https://www.fourbieexchange.com/listing/1973-chevrolet-k20-cheyenne"}"></head><body>
<header><nav><a href="/listings">LISTINGS</a></nav></header>
<div class="gallery"><a href="javascript:void(0);"><img alt="${h}-1" src="/media/k20-1.jpg"></a><a href="javascript:void(0);"><img alt="${h} - 2" data-src="https://fourbieexchange.com/media/k20-2.jpg" src="data:image/gif;base64,R0"></a></div>
<div><div><h1>${h}</h1>${o.sold || o.price === null ? "" : `<div><h4>${o.price ?? "$23,950"}</h4><p>Additional fees may apply. Confirm total price with dealer.</p></div>`}</div>
<div>${(o.rows ?? [["Year", "1973"], ["Make", `<a href="/listings/chevrolet">Chevrolet</a>`], ["Model", `<a href="/listings/chevrolet/k-series">K-Series</a>`], ["Odometer", "100,000"],
    ["Engine", "454 ci V8"], ["Fuel Type", "gasoline"], ["Transmission", "automatic"], ["Drivetrain", "4×4"], ["VIN / Chassis #", "CKY243J150151"],
    ["Seller", `<a href="/seller/b-b-auto-sales">B &amp; B Auto Sales</a>`], ["Location", "Brookings, SD"], ["Seller Stock #", "14762"], ["Title Status", "clean"]])
    .map(([k, v]) => `<div><h3>${k}</h3><div>${v}</div></div>`).join("")}</div>
<div><p><strong>Summary</strong></p><ul><li>454 V8</li><li>Automatic</li></ul><p>Here is a nice truck.</p></div></div>
<div><a href="/listing/1973-chevrolet-k20-cheyenne/out">View on Seller's Website</a>
${o.sold ? "<h3>This Vehicle Has Sold</h3><p>Shop a wide selection.</p>" : o.form === false ? "" : "<h3>Contact Seller</h3><form><input name=name><button>Send Message</button></form>"}</div>
<section><h2>${o.sold ? "This Vehicle Has Sold. Explore Similar Listings" : "You Might Also Like"}</h2>
<a href="/listing/1972-chevrolet-k20-4x4"><img alt="1972 Chevrolet K20 4x4" src="/media/other.jpg"><h4>$35,000</h4><h5>1972 Chevrolet K20 4x4</h5><span>Sold</span></a></section></body></html>`;
};
export const mapleUrl = "https://www.maplemotors.com/inventory/1972-chevrolet-c-10-swb-3795";
export const maple = (badge = "") => `<html><head><title>1972 Chevrolet C-10 SWB for sale - $24,900 - Stock #3795 | Maple Motors</title></head><body>
<main><h1>1972 Chevrolet C-10 SWB</h1><p>Stock #3795${badge ? `<span>${badge}</span>` : ""}</p><p>$24,900</p>
<button><img alt="1972 Chevrolet C-10 SWB - photo 1" src="/_next/image?url=https%3A%2F%2Fcdn.example.com%2F3795-1.jpg&amp;w=640&amp;q=75"></button>
<h2>Photo gallery</h2><ul><li><button><img alt="1972 Chevrolet C-10 SWB - photo 1" src="/_next/image?url=https%3A%2F%2Fcdn.example.com%2F3795-1.jpg&amp;w=128&amp;q=75"></button></li></ul>
<div><h2>Description</h2><div>350 V-8 engine, automatic transmission.</div></div><div><h2>Video</h2><iframe></iframe></div>
<aside><p>$24,900</p><a href="#inquire">Inquire now</a><ul><li><span>Sold as-is</span></li></ul><h2>Specifications</h2>
<table><tbody>${[["Stock number", "3795"], ["Year", "1972"], ["Make", "Chevrolet"], ["Model", "C-10 SWB"], ["Body style", "Truck"], ["Price", "$24,900"]].map(([k, v]) => `<tr><th>${k}</th><td>${v}</td></tr>`).join("")}</tbody></table></aside></main>
<section><h2>Similar cars for sale</h2><article><h3><a href="/inventory/x">1956 Chevrolet 3100 SWB</a></h3><div>$32,900</div></article></section></body></html>`;
export const affordableUrl = "https://www.affordableclassicsinc.com/vehicle/1018239/1969-CHEVROLET-CAMARO-SS-396";
export const affordable = () => `<html><head><title>1969 CHEVROLET CAMARO SS 396 - Affordable Classics inc.</title></head><body>
<table><tr><td><table><tr><td></td><td><h1>Chevrolet Camaro SS 396</h1><div>1969</div></td><td><div>$82,500</div></td></tr></table></td><td><table><tr><td></td><td><a href="sms:1">TEXT US</a></td></tr></table></td></tr></table>
<iframe src="/gallery"></iframe>
<table><tr><td><table>${[["VIN", "124379N521055"], ["Stock #", "512432"], ["Year", "1969"], ["Make", "Chevrolet"], ["Model", "Camaro"], ["Trim", "SS 396"], ["Body Style", "Coupe"], ["Doors", "2D"],
    ["Engine", "L34 396ci"], ["Transmission", "Manual"], ["Exterior Color", "<table><tr><td></td><td>Orange</td></tr></table>"]].map(([k, v]) => `<tr><td>${k}</td><td>${v}</td></tr>`).join("")}
<tr><td colspan="2"><div><h3>1969 Chevrolet Camaro SS 396 5-Speed</h3><ul><li>Runs and Drives Excellent</li></ul></div></td></tr></table></td><td><a href="/forms.php?cid=1018239&amp;t=1">MAKE AN OFFER</a></td></tr></table></body></html>`;

Deno.test("Fourbie: a live ad gives this truck, its asking price in dollars, its seller and place, and nothing of the other ads", () => {
  const p = parseDealerListing(fourbie(), fourbieUrl);
  assertEquals([p.platform, p.stock_id, p.url], ["fourbie_exchange", "1973-chevrolet-k20-cheyenne", fourbieUrl]);
  assertEquals([p.year, p.make, p.model, p.model_basis, p.vin], [1973, "Chevrolet", "K20 Cheyenne", "page_heading", "CKY243J150151"]);
  assertEquals([p.price, p.price_currency, p.source_price_text, p.source_attributes.price_currency_basis], [23950, "USD", "$23,950", "us_location"]);
  assertEquals([p.mileage, p.engine, p.transmission, p.location, p.seller_name], [100000, "454 ci V8", "automatic", "Brookings, SD", "B & B Auto Sales"]);
  assertEquals([p.availability, p.availability_basis], ["for_sale", "takes_inquiries"]);
  assertEquals(p.description, "Summary\n454 V8\nAutomatic\nHere is a nice truck.");
  assertEquals(p.image_urls, ["https://fourbieexchange.com/media/k20-1.jpg", "https://fourbieexchange.com/media/k20-2.jpg"]);
});

Deno.test("Fourbie: a sold ad is sold with no price; an ad that says neither is refused", () => {
  const p = parseDealerListing(fourbie({ sold: true }), fourbieUrl);
  assertEquals([p.availability, p.availability_basis, p.price, p.price_currency], ["sold", "sold_notice", null, null]);
  assertThrows(() => parseDealerListing(fourbie({ form: false }), fourbieUrl), Error, "dealer_sale_status_not_established");
});

Deno.test("Fourbie: the heading names the model, a seller's VIN placeholder is no VIN, and a dollar sign abroad stays text", () => {
  const rows = (o: Record<string, string>) => Object.entries({ Year: "1979", Make: "Chevrolet", Model: "-", "VIN / Chassis #": "Upon Request", Location: "Stow, MA", ...o }) as [string, string][];
  const p = parseDealerListing(fourbie({ heading: "Custom 1979 Chevy K20 4×4", rows: rows({}), price: "$24,900" }), fourbieUrl);
  assertEquals([p.model, p.vin, p.price], ["K20 4×4", null, 24900]);
  const abroad = parseDealerListing(fourbie({ heading: "1979 Chevrolet K20", rows: rows({ Location: "Calgary, AB" }), price: "$24,900" }), fourbieUrl);
  assertEquals([abroad.price, abroad.price_currency, abroad.source_price_text], [null, null, "$24,900"]);
  assertEquals(parseDealerListing(fourbie({ price: null }), fourbieUrl).price, null);
  assertEquals([modelAfterMake("1965 Dodge Power Wagon", 1965, "Dodge"), modelAfterMake("Restomod truck", 1965, "Dodge")], ["Power Wagon", null]);
});

Deno.test("two years on one page, another ad's document and a page with no labels are refused", () => {
  // Seen live: a K5 Blazer headed 1982 and tabled 1985.
  assertThrows(() => parseDealerListing(fourbie({ heading: "1982 Chevrolet K5 Blazer", rows: [["Year", "1985"], ["Make", "Chevrolet"], ["Model", "Blazer"]] }), fourbieUrl), Error, "dealer_identity_conflict");
  assertThrows(() => parseDealerListing(fourbie({ canonical: "https://fourbieexchange.com/listings" }), fourbieUrl), Error, "dealer_offer_identity_conflict");
  assertThrows(() => parseDealerListing("<html><h1>1973 Chevrolet K20</h1></html>", fourbieUrl), Error, "dealer_principal_not_established");
});

Deno.test("Maple Motors: the table and the description are read, a hold is kept, and 'Sold as-is' is not sold", () => {
  const p = parseDealerListing(maple("On hold"), mapleUrl);
  assertEquals([p.platform, p.year, p.make, p.model, p.price, p.price_currency, p.body_style], ["maple_motors", 1972, "Chevrolet", "C-10 SWB", 24900, "USD", "Truck"]);
  assertEquals([p.availability, p.source_availability, p.description], ["unknown", ["On hold"], "350 V-8 engine, automatic transmission."]);
  assertEquals(p.image_urls, ["https://cdn.example.com/3795-1.jpg"]);
  assertEquals(parseDealerListing(maple("Sold"), mapleUrl).availability, "sold");
});

Deno.test("Affordable Classics: nested tables give one car", () => {
  const p = parseDealerListing(affordable(), affordableUrl);
  assertEquals([p.stock_id, p.year, p.make, p.model, p.vin, p.price, p.color], ["1018239", 1969, "Chevrolet", "Camaro", "124379N521055", 82500, "Orange"]);
  assertEquals([p.availability, p.description], ["unknown", "1969 Chevrolet Camaro SS 396 5-Speed\nRuns and Drives Excellent"]);
});

Deno.test("only each site's own listing pages are identities, in one spelling", () => {
  assertEquals(dealerListing("https://www.fourbieexchange.com/listing/1985-chevrolet-k10-Silverado/")?.url, "https://fourbieexchange.com/listing/1985-chevrolet-k10-Silverado");
  assertEquals(dealerListing(affordableUrl + "/"), { platform: "affordable_classics", stock_id: "1018239", url: affordableUrl, fetch_url: affordableUrl + "/" });
  for (const u of ["https://fourbieexchange.com/listings", fourbieUrl + "/out", fourbieUrl + "?a=1", "https://www.maplemotors.com/inventory", "https://www.maplemotors.com/previous-inventory/x",
    "https://www.affordableclassicsinc.com/vehicle/x/1969-camaro", mapleUrl.replace(".com/", ".com.evil/")]) assertEquals(dealerListing(u), null);
  assertEquals([dealerParserVersion("maple_motors"), dealerSpecies("fourbie_exchange"), dealerSpecies("maple_motors"), dealerSpecies("gr_auto_gallery")], ["dealer_labelled_v1", "classifieds", "dealer", "dealer"]);
});
