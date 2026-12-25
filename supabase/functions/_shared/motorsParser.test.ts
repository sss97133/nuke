import { assertEquals, assertThrows } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { dealerListing, dealerParserVersion, parseDealerListing } from "./dealerParser.ts";
import { modelFromTitle } from "./motorsParser.ts";

export const slug = "1974-chevrolet-monte-carlo";
export const url = `https://www.gmtvgarage.com/listings/${slug}`;
/**
 * Order, labels and values as read off the live pages on 2026-12-25; the tags around them are synthetic. The carousel, the
 * menu's "Sold" link and the template's filler list are there because the real page has them and none is about this car.
 */
export const page = (o: {
  rows?: [string, string][]; title?: string; heading?: string; sold?: boolean; price?: string | null; canonical?: string; transmission?: string;
} = {}) => `<!doctype html><html><head><title>${o.title ?? "1974 Chevrolet Monte Carlo"} – GMTV Garage</title>
<link rel="canonical" href="${o.canonical ?? url + "/"}"></head><body>
<header><ul><li><a href="/inventory/?listing_status=sold">Sold</a></li></ul></header>
<h2>${o.title ?? "1974 Chevrolet Monte Carlo"}</h2>
<h1><span>${o.heading ?? "1974 Chevrolet"}</span> Monte Carlo 2 Door</h1>
${o.sold === false ? "" : "<div><span>Sold</span></div>"}
<a href="https://www.gmtvgarage.com/wp-content/uploads/2025/09/74-Monte-Carlo-4-scaled.jpg"><img src="https://www.gmtvgarage.com/wp-content/uploads/2025/09/74-Monte-Carlo-4-796x597.jpg"></a>
<a href="https://www.gmtvgarage.com/wp-content/uploads/2025/09/74-Monte-Carlo-3-scaled.jpg">+18 more</a>
<div><h3>Vehicle overview</h3></div><div><div><p>In original condition with only 2 documented owners.</p></div></div>
<div><div><i></i><span>Make</span><span>Chevrolet</span></div><div><i></i><span>Transmission</span><span>${o.transmission ?? "3-Speed Automatic"}</span></div></div>
<div><p>Lorem ipsum template filler.</p></div>
${o.price === null ? "<a href='#request'>Request car price</a>" : `<div class="p"><span>${o.price ?? "$38<span>,000</span>"}</span></div>`}
<table>${(o.rows ?? [["Body", "2 Door"], ["Make", "Chevrolet"], ["Model", "Monte Carlo"], ["Mileage", "28,382mi"], ["Engine", "350 V8"], ["Year", "1974"],
  ["Exterior Color", "Black with a White Top"], ["Interior Color", "Black"], ["VIN", "1H57H41699763"]]).map(([k, v]) => `<tr><td>${k}</td><td>${v}</td></tr>`).join("")}</table>
<section><a href="https://www.gmtvgarage.com/listings/1963-chevrolet-corvette-stingray/"><span>$175<span>,000</span></span> 1963 Chevrolet</a>
<a href="https://www.gmtvgarage.com/listings/1970-plymouth-duster/"><span>Sold</span> 1970 Plymouth Duster</a></section></body></html>`;

Deno.test("a sold page gives the car, its photos and the badge; the dollar amount stays the page's own words", () => {
  const p = parseDealerListing(page(), url);
  assertEquals([p.platform, p.stock_id, p.url], ["gmtv_garage", slug, url]);
  assertEquals([p.year, p.make, p.model, p.vin], [1974, "Chevrolet", "Monte Carlo", "1H57H41699763"]);
  assertEquals([p.mileage, p.engine, p.transmission, p.color, p.interior_color, p.body_style],
    [28382, "350 V8", "3-Speed Automatic", "Black with a White Top", "Black", "2 Door"]);
  assertEquals([p.availability, p.availability_basis], ["sold", "sold_badge"]);
  assertEquals([p.price, p.price_currency, p.source_price_text], [null, null, "$38,000"]);
  assertEquals(p.description, "In original condition with only 2 documented owners.");
  assertEquals(p.image_urls.length, 2);
  assertEquals(p.image_url, "https://www.gmtvgarage.com/wp-content/uploads/2025/09/74-Monte-Carlo-4-scaled.jpg");
});

Deno.test("no badge means the state is unknown, whatever the menu and the other cars on the page say", () => {
  const p = parseDealerListing(page({ sold: false, price: null }), url);
  assertEquals([p.availability, p.source_price_text], ["unknown", null]);
});

Deno.test("a table with no model takes it from the title after the year and make, and says so", () => {
  const p = parseDealerListing(page({ title: "1963 Chevrolet Corvette Stingray", heading: "1963 Chevrolet",
    rows: [["Make", "Chevrolet"], ["Mileage", "1199mi"], ["Year", "1963"], ["VIN", "30837S109277"]] }), url);
  assertEquals([p.model, p.model_basis, p.mileage], ["Corvette Stingray", "page_title", 1199]);
  assertEquals(modelFromTitle("1932 Original Boydster", 1932, "Plymouth"), null);
  // "1932 Original Boydster", tabled only as a 1932 Plymouth, has no model: nothing is made up.
  assertThrows(() => parseDealerListing(page({ title: "1932 Original Boydster", heading: "1932 Plymouth", rows: [["Make", "Plymouth"], ["Year", "1932"]] }), url), Error, "dealer_identity_incomplete");
});

Deno.test("two years on one page, another page's document and a page with no spec table are refused", () => {
  assertThrows(() => parseDealerListing(page({ title: "1979 Jeep Cherokee Chief", heading: "1984 Jeep",
    rows: [["Make", "Jeep"], ["Model", "Cherokee Chief"], ["Year", "1984"], ["VIN", "J9A17NN120639"]] }), url), Error, "dealer_identity_conflict");
  assertThrows(() => parseDealerListing(page({ canonical: "https://www.gmtvgarage.com/" }), url), Error, "dealer_offer_identity_conflict");
  assertThrows(() => parseDealerListing(page().replace(/<table>[\s\S]*<\/table>/, ""), url), Error, "dealer_principal_not_established");
});

Deno.test("a title without a year, a placeholder value and a short chassis number are read as they stand", () => {
  const p = parseDealerListing(page({ title: "Rolls Royce Silver Spirit", heading: "1982 Rolls-Royce",
    rows: [["Make", "Rolls-Royce"], ["Model", "Silver Spirit"], ["Year", "1982"], ["Interior Color", "n/a"], ["VIN", "G447638"]] }), url);
  assertEquals([p.interior_color, p.vin, p.mileage], [null, "G447638", null]);
});

Deno.test("only this host's listing pages are identities, with or without the closing slash", () => {
  assertEquals(dealerListing(url + "/"), { platform: "gmtv_garage", stock_id: slug, url, fetch_url: url + "/" });
  assertEquals(dealerListing("https://gmtvgarage.com/listings/10973")?.url, "https://www.gmtvgarage.com/listings/10973");
  for (const u of ["https://www.gmtvgarage.com/listings/", "https://www.gmtvgarage.com/inventory/", url + "?x=1", url.replace(".com/", ".com.evil/"),
    "https://www.streetsideclassics.com/listings/x"]) assertEquals(dealerListing(u), null);
  assertEquals([dealerParserVersion("gmtv_garage"), dealerParserVersion("gr_auto_gallery")], ["dealer_motors_v1", "dealer_microdata_v2"]);
});
