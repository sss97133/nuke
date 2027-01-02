import { assertEquals, assertThrows } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { DEALERS, dealerListing, dealerOwnLinks, dealerPace, dealerParserVersion, dealerSpecies, parseDealerListing } from "./dealerParser.ts";
import { carFromName } from "./flowParser.ts";
import { bodyText } from "./hybridFetcher.ts";

/**
 * Names, labels, values and their order as each site's pages showed them on 2027-01-01. Only JamesEdition's tags are the
 * site's own (from a page NUKE kept in April 2026); the other tags are made up, in a different shape for each site on purpose.
 */
const page = (body: string, head = "") => `<!doctype html><html><head>${head}</head><body><nav><a href="/">Home</a><a href="/sold">Sold</a></nav>${body}<footer>VIN: FOOTER123</footer></body></html>`;
const dl = (rows: [string, string][]) => `<dl>${rows.map(([k, v]) => `<dt>${k}</dt><dd>${v}</dd>`).join("")}</dl>`;
const more = `<section><h2>Similar Vehicles</h2><a href="/x"><img src="https://cdn.example.com/other.jpg" alt="other"><h3>1970 Ford Mustang</h3></a><p>Year: 1970</p><p>$1</p></section>`;
const pick = (p: ReturnType<typeof parseDealerListing>) => [p.platform, p.stock_id, p.year, p.make, p.model, p.vin, p.price, p.mileage, p.availability];

const je = "https://www.jamesedition.com/cars/chevrolet/corvette/1998-chevrolet-corvette-coupe-2d-for-sale-17659371";
const jamesEdition = (o: { price?: string; where?: string } = {}) => page(`<div class="gallery"><img src="https://img.jamesedition.com/listing_images/2026/04/12/a/je/1100xxs.jpg"></div>
<div class="je2-listing-info _compact"> <div> <h1>1998 Chevrolet Corvette Coupe 2D</h1> <div class="je2-listing-info__price"> ${o.price ?? "<span>$14,995</span>"} </div> </div> <div> <p>Portland, OR, United States</p> </div> </div>
<div class="je2-listing-specs"> <div class="je2-listing-specs__item"> <p>1998</p> <span>Year</span> </div> <div class="je2-listing-specs__item"> <p>85K Mi</p> <span>Mileage</span> </div> <div class="je2-listing-specs__item"> <p>8 Cylinder</p> <span>Engine</span> </div> </div>
<h2>About This Car</h2> <div class="je2-read-more__preview _original">CLEAN TITLE</div>
<h2>Car Details</h2> <div class="je2-listing-details-table"> <span>Year</span> <p>1998</p> <span>Location</span> <p>${o.where ?? "Portland, OR, United States"}</p> <span>Address</span> <p>1205 SE 82nd Ave</p> <span>Mileage</span> <p>85926 mi (138285 km)</p> <span>Engine</span> <p>8 Cylinder</p> <span>Gearbox</span> <p>Manual</p> <span>Car type</span> <p>Coupe</p> <span>Drive</span> <p>Lhd</p> <span>Drive train</span> <p>Rwd</p> <span>Fuel type</span> <p>Petrol</p> <span>Condition</span> <p>Used</p> <span>VIN</span> <p>1G1YY22G6W5108046</p> <span>Color</span> <p>Grey</p> <span>Interior color</span> <p>Black</p> <span>Internal Reference</span> <p>112056</p> </div>
<h2>Ask a Question</h2> <div><p aria-label="Agent name"> RICKIE'S AUTO LLC </p></div> <h2>For Sale by</h2> <p>2023</p>
<h2>You Might Also Like</h2><a href="/cars/b"><img src="https://img.jamesedition.com/listing_images/2026/04/12/other/je/1100xxs.jpg"><p>$99,000</p></a>`);

Deno.test("JamesEdition: the details table is read, not the strip that prints values before their labels, and only this car's photo", () => {
  const p = parseDealerListing(jamesEdition(), je);
  assertEquals(pick(p), ["jamesedition", "17659371", 1998, "Chevrolet", "Corvette Coupe 2D", "1G1YY22G6W5108046", 14995, 85926, "for_sale"]);
  assertEquals([p.engine, p.transmission, p.body_style, p.color, p.location], ["8 Cylinder", "Manual", "Coupe", "Grey", "Portland, OR, United States"]);
  assertEquals(p.image_urls, ["https://img.jamesedition.com/listing_images/2026/04/12/a/je/1100xxs.jpg"]);
});

Deno.test("JamesEdition: a converted price, a car abroad and a price on request keep no dollar amount", () => {
  const converted = parseDealerListing(jamesEdition({ price: "<span>$481,759</span><p>This price is converted from $900,000</p>", where: "Auckland, New Zealand" }), je);
  assertEquals([converted.price, converted.price_currency, converted.source_price_text], [null, null, "$481,759"]);
  assertEquals(parseDealerListing(jamesEdition({ where: "Calgary, Canada" }), je).price, null);
  assertEquals(parseDealerListing(jamesEdition({ price: "<span>Price on request</span>" }), je).price, null);
});

const fire = (extra: [string, string][] = []) => page(`<h1>1984 Porsche 911 Carrera</h1><div><span>Price</span><span>$89,981</span></div><p>Estimated payment <b>$1,412</b> a month</p>
${dl([...extra, ["Stock", "PO1984"], ["VIN", "WP0EB0910ES161114"], ["Dealer", "111 Motorcars"], ["Type", "Used"], ["Year", "1984"], ["Make", "Porsche"], ["Model", "911"], ["Mileage", "61,204"], ["Trim", "Carrera"], ["Model Number", "911"], ["Transmission", "Manual"], ["Exterior Color", "Guards Red"]])}${more}`);
Deno.test("111 Motorcars and Cascio Motors: the Price row is the price, whatever else the page charges", () => {
  const url = "https://www.111motorcars.com/vehicle-details/used-1984-porsche-911-carrera-franklin-tn-id-67082178";
  assertEquals(pick(parseDealerListing(fire(), url)), ["motorcars_111", "67082178", 1984, "Porsche", "911", "WP0EB0910ES161114", 89981, 61204, "unknown"]);
  const cascio = "https://www.casciomotors.com/vehicle-details/used-1960-chevrolet-bel-air-custom--scottsdale-az-id-60266543";
  assertEquals(pick(parseDealerListing(fire([["Starting Price", "$95,000"], ["Dealer Discount", "$5,019"]]), cascio)).slice(0, 2).concat(parseDealerListing(fire(), cascio).price as never), ["cascio_motors", "60266543", 89981]);
});

Deno.test("City of Cars: a spec list and a fee beside the price", () => {
  const url = "https://www.cityofcars.com/inventory/2018-cadillac-xt5-luxury-1GYKNDRS8JZ111666";
  const p = parseDealerListing(page(`<h1>2018 Cadillac XT5 Luxury</h1><div>$20,000</div><ul><li>Sale price: $20,000</li><li>CVR Fee: $34</li><li>Document Fee: $280</li></ul>
<table>${[["Mileage", "84,112"], ["Year", "2018"], ["Make", "Cadillac"], ["Model", "XT5"], ["Condition", "Used"], ["Trim", "Luxury"], ["Stock #", "T1666"], ["VIN", "1GYKNDRS8JZ111666"], ["Location", "Troy, MI"]].map(([k, v]) => `<tr><td>${k}</td><td>${v}</td></tr>`).join("")}</table>`), url);
  assertEquals(pick(p), ["city_of_cars", "1GYKNDRS8JZ111666", 2018, "Cadillac", "XT5", "1GYKNDRS8JZ111666", 20000, 84112, "unknown"]);
  assertEquals(p.location, "Troy, MI");
});

Deno.test("Garage Kept Motors: the page title carries the car; an empty table adds nothing, and (Sold) is sold", () => {
  const url = "https://www.garagekeptmotors.com/used-vehicle-1951-hudson-hornet-c-26";
  const html = (title: string) => page(`<h1>Our Collection</h1>${["PRICE", "Year", "make", "Model", "mileage", "VIN #"].map((k) => `<div><span>${k}</span></div>`).join("")}`, `<title>${title}</title>`);
  assertEquals(pick(parseDealerListing(html("Used 1951 Hudson Hornet For Sale ($29,900) | Garage Kept Motors Stock #23266"), url)), ["garage_kept_motors", "26", 1951, "Hudson", "Hornet", null, 29900, null, "for_sale"]);
  const sold = parseDealerListing(html("Used 1972 Plymouth Valiant Scamp For Sale (Sold) | Garage Kept Motors Stock #21GKM421"), url);
  assertEquals([sold.availability, sold.price, sold.model], ["sold", null, "Valiant Scamp"]);
  assertThrows(() => parseDealerListing(html("Garage Kept Motors"), url), Error, "dealer_principal_not_established");
});

Deno.test("Blue Chip Fleet: facts only, and a sold page with no price is sold", () => {
  const url = "https://www.bluechipfleet.com/inventory/v-ferrari-f12-tdf-tour-de-france-2017-rv11";
  const html = (price: string, title = "2017 Ferrari F12 TDF") => page(`<h1>2017 Ferrari F12 TDF</h1><p>${price}</p><p>† Includes $499 Dealer Handling Fee</p><p>${"A long description that belongs to the dealer. ".repeat(4)}</p>
${[["Exterior Color", "Giallo"], ["Mileage", "1,204"], ["VIN", "ZFF81BHA8H0224115"], ["Location", "Englewood, CO"], ["Stock No.", "BC2245"]].map(([k, v]) => `<div><p>${k}</p><p>${v}</p></div>`).join("")}`, `<title>${title}</title><meta property="og:image" content="https://www.bluechipfleet.com/a.jpg">`);
  const p = parseDealerListing(html("$4,275,000†"), url);
  assertEquals(pick(p), ["blue_chip_fleet", "v-ferrari-f12-tdf-tour-de-france-2017-rv11", 2017, "Ferrari", "F12 TDF", "ZFF81BHA8H0224115", 4275000, 1204, "for_sale"]);
  assertEquals([p.description, p.image_urls], [null, []]);
  assertEquals(parseDealerListing(html("", "2017 Ferrari F12 TDF — Sold | Blue Chip Fleet"), url).availability, "sold");
  assertThrows(() => parseDealerListing(html(""), url), Error, "dealer_sale_status_not_established");
});

Deno.test("dealers whose pages name the car only in the heading", () => {
  const row = (k: string, v: string) => `<li><strong>${k}:</strong> ${v}</li>`;
  const intl = "https://www.motorcars-intl.com/vehicle-details/1968-chevrolet-c-10-truck-85fdfc770ff7497ba6052f4b0907bca0";
  assertEquals(pick(parseDealerListing(page(`<h2>1968 Chevrolet C-10 Truck</h2><h1>1968 Chevrolet C-10 Truck</h1><p>Internet Price: $479,700</p><ul>${row("Exterior Color", "Green")}${row("Stock Number", "5113")}${row("Mileage", "1,020 mi")}${row("Title", "Clean")}${row("VIN", "CE148J122041")}</ul>`), intl)),
    ["motorcars_international", "85fdfc770ff7497ba6052f4b0907bca0", 1968, "Chevrolet", "C-10 Truck", "CE148J122041", 479700, 1020, "for_sale"]);
  const fantasy = "https://fantasyjunction.com/inventory/1970-chevrolet-camaro-imsa-gt-race-car-2";
// The page has no <h1>, and the price panel stands after the description.
  const f = parseDealerListing(page(`<a href="/p"><img src="https://storage.googleapis.com/fantasy-car-photos/cars/9/1.jpg"></a><h2>Description</h2><p><strong>1970 Chevrolet Camaro IMSA GT Race Car</strong></p><div>VIN – 124870N506291</div><div>Current Miles –19,189 miles</div><p>Sale Pending</p><h4>Inquire About This Car</h4>
<h2>$95,000</h2><h2>1970 Chevrolet</h2><h2>Camaro IMSA GT Race Car</h2><table>${[["VIN", "124870N506291"], ["Exterior Color", "White"], ["Mileage", "19184 Miles"], ["Engine", "V8"], ["Stock No.", "FJ2231"]].map(([k, v]) => `<tr><td>${k}</td><td>${v}</td></tr>`).join("")}</table>`, "<title>1970 Chevrolet Camaro IMSA GT Race Car | Fantasy Junction: brokers of special interest and collector cars</title>"), fantasy);
  assertEquals(pick(f), ["fantasy_junction", "1970-chevrolet-camaro-imsa-gt-race-car-2", 1970, "Chevrolet", "Camaro IMSA GT Race Car", "124870N506291", 95000, 19184, "unknown"]);
  assertEquals([f.source_availability, f.image_urls.length], [["On hold"], 1]);
  const mohr = "https://www.mohrimports.com/for-sale/porsche/8k-mile-2019-porsche-911-turbo-s-cabriolet-exclusive-series/1829.html";
  assertEquals(pick(parseDealerListing(page(`<h1>8k-Mile 2019 Porsche 911 Turbo S Cabriolet Exclusive Series</h1><div>Offered at:</div><div>VIN: WP0CD2A92KS144432</div><div>Transmission: PDK</div><div>Mileage: 8,012</div>`), mohr)),
    ["mohr_imports", "1829", 2019, "Porsche", "911 Turbo S Cabriolet Exclusive Series", "WP0CD2A92KS144432", null, 8012, "for_sale"]);
  const shop = "https://autogroup.theshopclubs.com/inventory/chevrolet/corvette/501170";
  assertEquals(pick(parseDealerListing(page(`<h1>2025 CHEVROLET CORVETTE</h1><div>$125,150 * <small>[*Includes Dealer Fees]</small></div>${dl([["Year", "2025"], ["Make", "CHEVROLET"], ["Model", "CORVETTE"], ["Mileage", "2,105"], ["VIN", "1G1YC3D46S5501170"], ["Stock No", "501170"]])}`), shop)),
    ["the_shop_clubs", "501170", 2025, "CHEVROLET", "CORVETTE", "1G1YC3D46S5501170", 125150, 2105, "unknown"]);
  const prix = "https://grandprixclassics.com/vehicle/2016-porsche-cayman-gt4";
  assertEquals(pick(parseDealerListing(page(`<h1>2016 Porsche Cayman GT4</h1><p>Price: Inquire</p>${[["Year", "2016"], ["Make", "Porsche"], ["Model", "Cayman GT4"], ["Color", "White"], ["Vin#", "WP0AC2A88GK191415"], ["Miles", "12,004"]].map(([k, v]) => `<div>${k}</div><div>${v}</div>`).join("")}`), prix)),
    ["grand_prix_classics", "2016-porsche-cayman-gt4", 2016, "Porsche", "Cayman GT4", "WP0AC2A88GK191415", null, 12004, "unknown"]);
});

Deno.test("the small ones: a price in the name line, a status word, and a page that states almost nothing", () => {
  const hartek = "https://hartek.org/2017-jeep-gr-cher-summit";
  const html = (p: string) => page(`<h1>2017 Jeep Grand Cherokee Summit Edition - ${p}</h1><p>Year: 2017</p><p>Make: Jeep</p><p>Model: Grand Cherokee Summit</p><p>Miles: 110,000</p>`);
  assertEquals(pick(parseDealerListing(html("$18000"), hartek)), ["hartek", "2017-jeep-gr-cher-summit", 2017, "Jeep", "Grand Cherokee Summit", null, 18000, 110000, "unknown"]);
  assertEquals(parseDealerListing(html("$ SOLD"), hartek).availability, "sold");
  const griots = "https://www.griotsmotors.com/inventory-cars/1977-chevrolet-k10";
  const g = (s: string) => page(`<p>${s}</p><h1>1977 Chevrolet K10</h1><p>Color: Blue</p><p>Mileage: 61,000</p>`);
  assertEquals([parseDealerListing(g("Active"), griots).availability, parseDealerListing(g("Sold"), griots).availability], ["for_sale", "sold"]);
  const wob = parseDealerListing(page(`<h1>Ex-George Foreman 1959 Chevrolet Impala Convertible</h1><p>Price Available on Request</p>`), "https://wobcars.com/product/ex-george-foreman-1959-chevrolet-impala-convertible");
  assertEquals([wob.year, wob.make, wob.model, wob.price, wob.vin], [1959, "Chevrolet", "Impala Convertible", null, null]);
});

Deno.test("a name gives a car only when a known make follows the year", () => {
  assertEquals(carFromName("Mid-Engined Honda K-Series–Powered 1993 Rover Mini 6-Speed"), { year: 1993, make: "Rover", model: "Mini 6-Speed" });
  assertEquals(carFromName("1998 Mercedes Benz SL500"), { year: 1998, make: "Mercedes-Benz", model: "SL500" });
  assertEquals(carFromName("2024 Mercedes GLB 250"), { year: 2024, make: "Mercedes-Benz", model: "GLB 250" });
  assertEquals(carFromName("1950 Chevy 3100 5 Window Pick Up"), { year: 1950, make: "Chevrolet", model: "3100 5 Window Pick Up" });
  for (const name of ["2021 inTech 26' Trailer", "2011 ATC Trailer", "Pontiac Firebird-Bodied BA/FC Funny Car", "1968 Pontaic Bonneville", "1965 Ford"]) assertEquals(carFromName(name), null);
});

Deno.test("two years, two cars' documents and a page with no name are refused", () => {
  const url = "https://grandprixclassics.com/vehicle/1954-bentley-r-type-continental";
  assertThrows(() => parseDealerListing(page(`<h1>1954 Bentley R-Type Continental</h1><p>Year: 1952</p>`), url), Error, "dealer_identity_conflict");
  assertThrows(() => parseDealerListing(page(`<h1>1954 Bentley R-Type Continental</h1>`, `<link rel="canonical" href="https://grandprixclassics.com/vehicle/2018-porsche-turbo">`), url), Error, "dealer_offer_identity_conflict");
  assertThrows(() => parseDealerListing(page(`<p>Just a moment</p>`), url), Error, "dealer_principal_not_established");
});

Deno.test("every flow site: its own pages are identities, its list pages are not, and its pace is kept", () => {
  for (const [platform, d] of Object.entries(DEALERS)) {
    if (!("layout" in d) || d.layout !== "flow") continue;
    assertEquals([dealerParserVersion(platform as never), dealerOwnLinks(platform as never)], ["dealer_flow_v4", true], platform);
    assertEquals(dealerListing(`https://${d.host}/`), null);
    if ("current" in d) assertEquals(dealerListing(d.current as string), null, platform);
    assertEquals("current" in d || !!(d.flow as { live?: RegExp }).live, true, `${platform} has no way to tell a car for sale`);
  }
  assertEquals([dealerPace("motorcars_international"), dealerSpecies("jamesedition"), dealerSpecies("mohr_imports")], [{ everyMs: 30000, pages: 1 }, "aggregator", "dealer"]);
  assertEquals(dealerListing("https://www.mohrimports.com/cars-sold/ford/2006-ford-gt/1828.html"), null);
});

Deno.test("a zipped sitemap is read, and a plain page is left as it is", async () => {
  const xml = "<urlset><loc>https://www.111motorcars.com/x</loc></urlset>";
  const zipped = new Response(new Blob([xml]).stream().pipeThrough(new CompressionStream("gzip")));
  assertEquals(await bodyText(zipped, "https://www.111motorcars.com/sitemap-vehicle.xml.gz"), xml);
  assertEquals(await bodyText(new Response(xml), "https://www.111motorcars.com/sitemap-vehicle.xml.gz"), xml);
  assertEquals(await bodyText(new Response("é"), "https://www.cityofcars.com/"), "é");
});

Deno.test("Autosport Designs: the title says for sale, sold, or price on request", () => {
  const url = "https://www.autosportdesigns.com/used-vehicle-2006-aston-martin-v12-vanquish-s-c-2518", html = (title: string) => page(`<h1>Inventory</h1>${dl([["Year", ""], ["VIN #", ""]])}`, `<title>${title}</title>`);
  assertEquals(pick(parseDealerListing(html("Used 2006 Aston Martin V12 Vanquish S For Sale (Call for price) | Autosport Designs, Inc. Stock #AMVQS06"), url)), ["autosport_designs", "2518", 2006, "Aston Martin", "V12 Vanquish S", null, null, null, "for_sale"]);
  assertEquals(parseDealerListing(html("Used 2006 Aston Martin V12 Vanquish S For Sale (Sold) | Autosport Designs, Inc. Stock #AMVQS06"), url).availability, "sold");
});

const vault = (heading: string) => page(`<h3>${heading}</h3><h4>2023 PORSCHE 911 GT3 (992)</h4><h4>VEHICLE SPECIFICATIONS</h4><p><strong>YEAR:</strong> 2023<br><strong>MAKE:</strong> Porsche<br><strong>MODEL:</strong> 911 GT3 (992)<br><strong>BODY STYLE:</strong> Coupe<br><strong>VIN:</strong> WP0AC2A93PS270830<br><strong>MILEAGE:</strong> 3,691 miles<br><strong>EXTERIOR:</strong> Chalk (M9A)<br><strong>TRANSMISSION:</strong> 7-Speed PDK<br><strong>ORIGINAL MSRP:</strong> <a href="/s.jpg">$228,840 (Window Sticker)</a></p>
<h4>OVERVIEW</h4><p>One owner since new, garaged and driven sparingly, and always serviced by a Porsche dealership in Indianapolis.</p><h4>FACTORY OPTIONS &amp; EQUIPMENT</h4><p><strong>EXTERIOR</strong></p><p>• Chalk Exterior (M9A)</p>`, `<title>2023 Porsche 911 GT3 - Chalk — MOTORVAULT</title>`);
Deno.test("Motor Vault: the heading's price is the price, not the original sticker, and a heading without one is not for sale", () => {
  const url = "https://www.motorvault.com/2023-porsche-911-gt3-chalk", p = parseDealerListing(vault("2023 Porsche 911 gt3 - $269,000"), url);
  assertEquals(pick(p), ["motor_vault", "2023-porsche-911-gt3-chalk", 2023, "Porsche", "911 GT3 (992)", "WP0AC2A93PS270830", 269000, 3691, "for_sale"]);
  assertEquals([p.color, p.transmission, p.body_style], ["Chalk (M9A)", "7-Speed PDK", "Coupe"]);
  const k = parseDealerListing(vault("2023 Porsche 911 gt3 - $16.5k"), url);
  assertEquals([k.price, k.source_price_text], [16500, "$16,500"]);
  assertEquals(parseDealerListing(vault("2023 Porsche 911 gt3 - POA"), url).price, null);
  assertEquals(parseDealerListing(vault("2023 Porsche 911 gt3 - SOLD"), url).availability, "sold");
  assertThrows(() => parseDealerListing(vault("2023 Porsche 911 gt3 - COMING SOON TO BAT"), url), Error, "dealer_sale_status_not_established");
});

// From the first live reads, 2027-01-02: these tags and lines are the sites' own.
Deno.test("Motorcars International's page has no <h1>: the first line that names a car is its name", () => {
  const url = "https://www.motorcars-intl.com/vehicle-details/2000-bmw-z3-2-3-convertible-7db2a984f1784b65ac5965111cc5c76d", name = "2000 BMW Z3 2.3 2-Door Convertible";
  const row = (k: string, v: string) => `<div><strong>${k}:</strong>\r\n                            \u00a0\u00a0<span>${v}</span></div>`;
  const p = parseDealerListing(page(`<div><a href="/">Inventory</a></div><div>Please wait...</div><h2>${name}</h2>${row("Exterior Color", "Titanium Silver Metallic")}${row("Stock Number", "C6688")}${row("Mileage", "42,934")}${row("Transmission", "Automatic")}${row("Title", "Clear")}${row("VIN", "4USCH9346YLG03776")}${row("Internet Price", "$9,900")}
<div>Ask the Seller a Question</div><div>${name}</div><div>VIN:</div><div>4USCH9346YLG03776</div>`, `<title>2000 BMW Z3 2.3 for sale in MO</title><link rel="canonical" href="${url}">`), url);
  assertEquals(pick(p), ["motorcars_international", "7db2a984f1784b65ac5965111cc5c76d", 2000, "BMW", "Z3 2.3 2-Door Convertible", "4USCH9346YLG03776", 9900, 42934, "for_sale"]);
  const titled = parseDealerListing(page(`<div>Year</div><div>2000</div><div>Internet Price: $9,900</div>`, `<title>2000 BMW Z3 2.3 | Motorcars International</title>`), url);
  assertEquals([titled.make, titled.model], ["BMW", "Z3 2.3"]);
});

Deno.test("City of Cars: the miles printed under the name, and the gallery whose alt text holds the name", () => {
  const url = "https://www.cityofcars.com/inventory/2023-chevrolet-suburban-rst-1GNSKEKT6PR309007", at = "https://static.overfuel.com/photos/370/2184863/";
  const p = parseDealerListing(page(`<img alt="City of Cars" src="https://static.overfuel.com/logo.webp"><img alt="Black 2023 Chevrolet Suburban RST for sale in Troy, MI" src="${at}a.webp"><img alt="Another view of 2023 Chevrolet Suburban RST for sale in Troy, MI at City of Cars" src="${at}b.webp">
<h1>2023 Chevrolet Suburban RST</h1><div>97,331 miles</div><div>Price</div><div>$38,000</div><div>Estimated Payment</div><div>$566</div>${dl([["Stock #", "am260684"], ["VIN", "1GNSKEKT6PR309007"]])}`), url);
  assertEquals([p.mileage, p.price, p.image_urls], [97331, 38000, [`${at}a.webp`, `${at}b.webp`]]);
});

Deno.test("Griots Motors: its gallery has no alt text; the thumbnails are the same pictures", () => {
  const url = "https://www.griotsmotors.com/inventory-cars/1962-jaguar-xke-series", at = "https://www.griotsmotors.com/wp-content/uploads/2026/12/";
  const p = parseDealerListing(page(`<p>Active</p><h1>1962 Jaguar XKE Series</h1><img src="${at}JD_8243-web.png" alt=""><img src="${at}JD_8102-web-1500x824.png" alt=""><img src="${at}JD_8243-web-208x104.png" alt=""><p>Mileage: 7,000</p><p>Price: INQUIRE NOW</p>`), url);
  assertEquals([p.mileage, p.price, p.image_urls], [7000, null, [`${at}JD_8243-web.png`, `${at}JD_8102-web-1500x824.png`]]);
});

Deno.test("Fantasy Junction: the list's sort pages are not cars", () => {
  for (const page of ["year", "make", "price"]) assertEquals(dealerListing(`https://fantasyjunction.com/inventory/${page}`), null);
});

Deno.test("Grand Prix Classics and Wob: several headings, one of them this car's", () => {
  const cdn = "https://cdn.prod.website-files.com/64c03f315f72ae2327890476/6a865858a41aea88456695d5_IMG_4074.jpg";
  const nsx = parseDealerListing(page(`<h1>1998 Acura NSX-T</h1><p><strong>Year: </strong>1998</p><p><strong>Make:</strong> Acura</p><p><strong>Model: </strong>NSX-T</p><p><strong>Vin#:</strong> JH4NA2165WT000082</p><p><strong>Miles:</strong> 12,854</p>
<img src="${cdn}" alt=""><img src="https://cdn.prod.website-files.com/64c03f315f72ae2327890451/footer.png" alt=""><h1>Image Gallery</h1><h1>Image Gallery</h1><div>Price:</div><div>Inquire</div>`), "https://grandprixclassics.com/vehicle/1998-acura-nsx-t");
  assertEquals([...pick(nsx).slice(2), nsx?.image_urls], [1998, "Acura", "NSX-T", "JH4NA2165WT000082", null, 12854, "unknown", [cdn]]);
  const shot = "https://wobcars.com/wp-content/uploads/2025/12/36A1395-1.jpg";
  const miura = parseDealerListing(page(`<img src="https://wobcars.com/wp-content/uploads/2023/01/logo-black-scaled.png"><h1>1968 Lamborghini Miura P400</h1><img src="${shot}"><div>Price Available on Request</div><div>Submit an Offer or Request a Price</div>
<h4>Other Vehicles in Our Inventory</h4><h1><a href="/product/x/">27k-Mile 2002 Ferrari 575M Maranello</a></h1><img src="https://wobcars.com/wp-content/uploads/2024/01/other.jpg"><h1>1968 Lamborghini Miura P400</h1>`), "https://wobcars.com/product/1968-lamborghini-miura-p400/");
  assertEquals([...pick(miura).slice(2), miura?.image_urls], [1968, "Lamborghini", "Miura P400", null, null, null, "unknown", [shot]]);
});

Deno.test("Mohr Imports: the gallery's pictures, and a spec line is not a description", () => {
  const shot = "https://www.mohrimports.com/thumb_cache/725x475/c75590c444e1d3d32b5e5884b9597d04.jpg";
  const car = parseDealerListing(page(`<h1>2024 Porsche 911 S/T Heritage Design</h1><div>Offered at:</div><img src="${shot}" alt=""><img src="https://www.mohrimports.com/themes/default/images/logo.png">
<div><b>Interior Color:</b> Classic Cognac Leather Upholstery w/Cloth Seat Inserts</div><p>This 2024 Porsche 911 S/T is one of 1,963 produced and was optioned with the Heritage Design Package.</p>`), "https://www.mohrimports.com/for-sale/porsche/2024-porsche-911-s-t-heritage-design/1830.html");
  assertEquals([car?.image_urls, car?.interior_color, car?.description], [[shot], "Classic Cognac Leather Upholstery w/Cloth Seat Inserts", "This 2024 Porsche 911 S/T is one of 1,963 produced and was optioned with the Heritage Design Package."]);
});

Deno.test("Cascio Motors: the price has no label of its own, and the next car's is under Similar vehicles", () => {
  const url = "https://www.casciomotors.com/vehicle-details/used-1960-chevrolet-bel-air-custom--scottsdale-az-id-60266543";
  const p = parseDealerListing(page(`<div>1960 Chevrolet Bel Air Custom</div><div>$52,000</div><h1>1960 Chevrolet Bel Air Custom</h1><div>400ci,</div><div>VIN</div><div>015110127370</div><div>Mileage</div><div>5,212</div><div>$52,000</div>
<div>SIMILAR VEHICLES</div><div>2026 Porsche 911</div><div>$219,950</div>`), url);
  assertEquals([p.price, p.mileage], [52000, 5212]);
});

Deno.test("The Shop Clubs: the gallery keeps each picture's address in data-lazy", () => {
  const shot = "https://imagescf.dealercenter.net/320/240/202612-ee1ffe3ab1d64fc1a28d710f8a5a735d.jpg";
  const p = parseDealerListing(page(`<h1>1965 BUICK RIVIERA</h1><div>$65,150</div><img alt="1965 BUICK RIVIERA" data-lazy="${shot}" src=""><div>Year</div><div>1965</div>`), "https://autogroup.theshopclubs.com/inventory/buick/riviera/952489/");
  assertEquals([p.price, p.image_urls], [65150, [shot]]);
});

Deno.test("Motorcars International: a price on request is for sale, and an exempt odometer still reads", () => {
  const p = parseDealerListing(page(`<h2>1999 Cadillac Eldorado 2-Door Coupe</h2><div>Mileage:</div><div>Exempt - 115,484</div><div>VIN:</div><div>1G6EL12Y7XU613678</div><div>Please Call for Our Price</div>`), "https://www.motorcars-intl.com/vehicle-details/1999-cadillac-eldorado-coupe-c196bfc0d08d47bc98575fddb4652be6");
  assertEquals(pick(p).slice(2), [1999, "Cadillac", "Eldorado 2-Door Coupe", "1G6EL12Y7XU613678", null, 115484, "for_sale"]);
});

Deno.test("111 Motorcars: a replica keeps the word when its Model row leaves it out", () => {
  const url = "https://www.111motorcars.com/vehicle-details/used-1956-porsche-spyder-replica-vintage-spyders-franklin-tn-id-66611336";
  const p = parseDealerListing(page(`<h1>1956 Porsche Spyder Replica Vintage Spyders</h1>${dl([["Year", "1956"], ["Make", "Porsche"], ["Model", "Spyder"], ["Price", "$59,981"]])}`), url);
  assertEquals([p.model, p.price], ["Spyder Replica Vintage Spyders", 59981]);
});
