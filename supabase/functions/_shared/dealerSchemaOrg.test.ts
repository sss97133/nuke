import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { registerSchemaOrgDealers, dealerListing, parseDealerListing, dealerHost, isNativeDealer, dealerConfig, schemaOrgDealerFromFeed } from "./dealerParser.ts";
const ok = (c: boolean, m: string) => assertEquals(c, true, m);

Deno.test("registered schema.org dealers: registry rows, listing keys and the publisher's own vehicle assertions", () => {
  const feed = { source_slug: "dlr_fantasyjunction_com", display_name: "Fantasy Junction", search_criteria: { fetch_strategy: "dealer_schema_org", host: "www.fantasyjunction.com", observation_source_slug: "fantasy-junction", listing_url_regex: "^https://www\\.fantasyjunction\\.com/cars/(\\d+)/[a-z0-9-]+/?$", event_name: "Fantasy Junction" } };
  ok(registerSchemaOrgDealers([feed, { source_slug: "x", search_criteria: { fetch_strategy: "dealer_schema_org", host: "a.com", observation_source_slug: "a", listing_url_regex: "^https://a\\.com/\\d+$" } }]) === 1, "group-less regex refused");
  const url = "https://www.fantasyjunction.com/cars/4321/1967-porsche-911s";
  ok(dealerHost(url) === "dlr_fantasyjunction_com", "host");
  ok(dealerListing(url)?.stock_id === "4321", "listing key");
  ok(dealerListing("https://www.fantasyjunction.com/about") === null, "non-listing refused");
  ok(isNativeDealer("dlr_fantasyjunction_com") && dealerConfig("dlr_fantasyjunction_com")?.parser === "dealer_schema_org_v1", "config");
  ok(dealerListing("https://www.streetsideclassics.com/vehicles/10608-cha/1966-chevrolet-corvette-coupe")?.platform === "streetside_classics", "fixed dealer intact");
  const car = (extra: Record<string, unknown> = {}) => ({ "@context": "https://schema.org", "@type": "Car", name: "1967 Porsche 911S", url, brand: { "@type": "Brand", name: "Porsche" }, model: "911S", vehicleModelDate: "1967", vehicleIdentificationNumber: "308123", mileageFromOdometer: { "@type": "QuantitativeValue", value: "45000", unitCode: "SMI" }, image: ["https://cdn.x.com/a.jpg", "http://insecure/b.jpg"], offers: { "@type": "Offer", price: "189500", priceCurrency: "USD", availability: "https://schema.org/InStock" }, ...extra });
  const page = (...nodes: unknown[]) => `<html><head>${nodes.map(n => `<script type="application/ld+json">${JSON.stringify(n)}</script>`).join("")}</head><body></body></html>`;
  const f = parseDealerListing(page(car(), { "@type": "Organization", name: "FJ" }), url);
  ok(f.year === 1967 && f.make === "Porsche" && f.model === "911S" && f.price === 189500 && f.price_currency === "USD" && f.availability === "in_stock", "fields");
  ok(f.image_urls.length === 1 && f.vin === "308123", "images https only, vin");
  const sold = () => parseDealerListing(page(car({ offers: { "@type": "Offer", price: "1", priceCurrency: "USD", availability: "https://schema.org/SoldOut" } })), url);
  let threw = ""; try { sold(); } catch (e) { threw = (e as Error).message; } ok(threw === "dealer_live_offer_not_established", "sold refused");
  const other = car({ url: "https://www.fantasyjunction.com/cars/9999/other", name: "1972 Ferrari", brand: "Ferrari", model: "Dino" });
  ok(parseDealerListing(page(car(), other), url).make === "Porsche", "principal chosen by URL among similar cars");
  threw = ""; try { parseDealerListing(page({ ...car(), url: undefined }, { ...other, url: undefined }), url); } catch (e) { threw = (e as Error).message; } ok(threw === "dealer_principal_not_established", "ambiguous refused");
  threw = ""; try { parseDealerListing(page(car({ model: undefined })), url); } catch (e) { threw = (e as Error).message; } ok(threw === "dealer_identity_incomplete", "incomplete refused");
  const graph = { "@context": "https://schema.org", "@graph": [{ "@type": "WebPage" }, car({ offers: [{ price: "100", priceCurrency: "USD" }, { price: "200", priceCurrency: "USD" }] })] };
  const g = parseDealerListing(page(graph), url); ok(g.price === null && g.make === "Porsche", "graph + conflicting prices stay unknown");
  const micro = `<div itemscope itemtype="https://schema.org/Car"><span itemprop="name">1967 Porsche 911S</span><meta itemprop="vehicleModelDate" content="1967"><span itemprop="brand">Porsche</span><span itemprop="model">911S</span><div itemprop="offers" itemscope itemtype="https://schema.org/Offer"><meta itemprop="price" content="150000"><meta itemprop="priceCurrency" content="USD"></div></div>`;
  const m = parseDealerListing(`<html><body>${micro}</body></html>`, url); ok(m.make === "Porsche" && m.price === 150000, "microdata");
  ok(schemaOrgDealerFromFeed({ source_slug: "gr_auto_gallery", search_criteria: feed.search_criteria }) === null, "fixed slug not re-registered");

});
