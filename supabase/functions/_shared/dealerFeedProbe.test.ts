import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { dealerFeedSlug, dealerSourceSlug, inferListingPattern, inventoryIndexCandidates, sameOriginAnchors } from "./dealerFeedProbe.ts";
import { osmPlaceCandidates, ownWebsite } from "../discover-osm-places/places.ts";

const home = "https://www.example-classics.com/";
const html = `<html><body><nav><a href="/inventory">Our Inventory</a><a href="/about">About</a><a href="https://facebook.com/x">fb</a></nav>
<a href="/vehicles/10231/1967-ford-mustang">Mustang</a><a href="/vehicles/10232/1969-chevrolet-camaro">Camaro</a>
<a href="/vehicles/10233/1972-porsche-911">911</a><a href="/vehicles/10233/1972-porsche-911#photos">911 again</a>
<a href="/blog/2024/10/show-recap">blog</a><a href="/vehicles?page=2">next</a></body></html>`;

Deno.test("an inventory page's repeated detail links establish the listing pattern and its key", () => {
  const anchors = sameOriginAnchors(html, home);
  assertEquals(anchors.some(a => a.href.includes("facebook")), false);
  const p = inferListingPattern(home, anchors)!;
  assertEquals(p.keys, ["10231", "10232", "10233"]);
  const re = new RegExp(p.regex, "i");
  assertEquals(re.exec("https://www.example-classics.com/vehicles/10233/1972-porsche-911")?.[1], "10233");
  assertEquals(re.test("https://www.example-classics.com/blog/2024/10/show-recap"), false);
  assertEquals(inventoryIndexCandidates(home, anchors)[1], "https://www.example-classics.com/inventory");
});

Deno.test("two listings, query-keyed families and slugs", () => {
  assertEquals(inferListingPattern(home, sameOriginAnchors(`<a href="/cars/101">a</a><a href="/cars/102">b</a>`, home)), null);
  const q = inferListingPattern(home, sameOriginAnchors(`<a href="/detail.php?id=5501">a</a><a href="/detail.php?id=5502">b</a><a href="/detail.php?id=5503">c</a>`, home))!;
  assertEquals(new RegExp(q.regex).exec("https://www.example-classics.com/detail.php?id=5502")?.[1], "5502");
  assertEquals(dealerSourceSlug("www.Example-Classics.com"), "example-classics-com");
  assertEquals(dealerFeedSlug("www.example-classics.com"), "dlr_example_classics_com");
});

Deno.test("OpenStreetMap places keep their own website and coordinates; chains collapse by domain", () => {
  assertEquals(ownWebsite("https://www.facebook.com/shop"), null);
  assertEquals(ownWebsite("www.Joes-Garage.com/contact"), "https://joes-garage.com");
  const c = osmPlaceCandidates([
    { type: "node", id: 1, lat: 36.1, lon: -115.1, tags: { name: "Joe's Garage", shop: "car_repair", website: "https://joes-garage.com", "addr:city": "Las Vegas" } },
    { type: "way", id: 2, center: { lat: 36.2, lon: -115.2 }, tags: { name: "Joe's Garage North", shop: "car_repair", website: "joes-garage.com" } },
    { type: "node", id: 3, lat: 1, lon: 1, tags: { name: "No Site Motors", shop: "car" } },
  ], "NV", "2026-12-20T00:00:00Z");
  assertEquals(c.length, 1);
  assertEquals(c[0].external_keys.map((k: any) => k.value), ["node/1", "way/2"]);
  assertEquals([c[0].latitude, c[0].state, c[0].city], [36.1, "NV", "Las Vegas"]);
});
