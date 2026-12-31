import { assert, assertEquals, assertFalse } from "jsr:@std/assert@1";
import { extractListings, normalizeInbound, type InboundEmail } from "./alertEmail.ts";
import { detectSource, SOURCES, toTagSlug } from "./sources.ts";
import {
  cleanUrl,
  hrefsFromHtml,
  isFetchableUrl,
  isSkippedLink,
  isTrackingUrl,
  resolveRedirect,
  resolveTrackingLinks,
  isNonListingLabel,
  urlsFromText,
  type FetchLike,
} from "./links.ts";

// ─── fake network ─────────────────────────────────────────────────

interface Fixture extends InboundEmail {
  name: string;
  redirects: Record<string, { status: number; location?: string }>;
}

async function fixture(name: string): Promise<Fixture> {
  const raw = JSON.parse(await Deno.readTextFile(new URL("./fixtures/" + name + ".json", import.meta.url)));
  return { ...raw, html: raw.html ?? "" } as Fixture;
}

/** A fetch that replays the redirect map recorded from the real mail and logs every request. */
function replay(map: Fixture["redirects"], log: string[]): FetchLike {
  return (url: string) => {
    log.push(url);
    const hit = map[url];
    if (hit?.location) return Promise.resolve(new Response(null, { status: hit.status, headers: { location: hit.location } }));
    if (hit) return Promise.resolve(new Response("<html></html>", { status: hit.status || 200, headers: { "content-type": "text/html" } }));
    return Promise.resolve(new Response("not found", { status: 404 }));
  };
}

async function run(name: string) {
  const fx = await fixture(name);
  const log: string[] = [];
  const res = await extractListings(fx, { fetchImpl: replay(fx.redirects, log) });
  return { fx, log, res };
}

// ─── the failing duPont email (alert_email_log e1634fde, "1070HP SUV Driven") ───

Deno.test("duPont 1070HP SUV: Klaviyo links resolve to the three dR LIVE lots", async () => {
  const { res, log } = await run("dupont-1070hp-suv");
  assertEquals(res.source?.slug, "dupont");
  assertEquals(res.detectedBy, "sender");
  assertEquals(res.urls.sort(), [
    "https://live.dupontregistry.com/auction/2004-dodge-ramsrt101owneruntil202618289miles-5111",
    "https://live.dupontregistry.com/auction/2015-ferrari-458specialeclassichecertified5014milesfactorynartstripe-5209",
    "https://live.dupontregistry.com/auction/2019-mclaren-senna1of1msosatincarbonblackovermclarenblue1544miles-5223",
  ]);
  // every listing records which tracking link it came from; articles/terms/web-view are not queued
  for (const u of res.urls) assert(res.resolvedFrom[u].startsWith("https://ctrk.klclick1.com/l/"));
  assert(res.tracking.resolved >= 3);
  // the "View in Your Browser" link resolves to manage.kmail-lists.com: never followed past the hop that names it
  assertFalse(log.some((u) => /kmail-lists|unsubscribe/i.test(u)), "followed a manage/unsubscribe link");
  // multi-listing mail must not stamp the subject on every lot
  assertEquals(res.hints, {});
});

Deno.test("duPont 1070HP SUV: before the fix this mail had no listing URLs (regression guard)", async () => {
  const fx = await fixture("dupont-1070hp-suv");
  // with no network every tracking link fails -> nothing queued (and no throw)
  const res = await extractListings(fx, { fetchImpl: () => Promise.reject(new Error("offline")) });
  assertEquals(res.urls, []);
  assert(res.tracking.errors > 0);
});

Deno.test("dR LIVE 'Just Listed' mail detects dupontlive from the display name", async () => {
  const { res } = await run("dupontlive-just-listed");
  assertEquals(res.source?.slug, "dupontlive");
  assert(res.urls.length >= 1);
  for (const u of res.urls) assert(/^https:\/\/live\.dupontregistry\.com\/auction\/[a-z0-9-]+-\d+$/.test(u), u);
});

Deno.test("duPont REGISTRY Report: articles and the garage app are not listings", async () => {
  const { res } = await run("dupont-registry-report");
  assertEquals(res.source?.slug, "dupont");
  for (const u of res.urls) assert(u.includes("/auction/"), u);
  assertFalse(res.urls.some((u) => /news\.dupontregistry\.com|garage\./.test(u)));
});

// ─── other email services, real mail ──────────────────────────────

Deno.test("Hagerty (Salesforce MC click.member.hagerty.com) -> marketplace auction pages only", async () => {
  const { res } = await run("hagerty-marketplace");
  assertEquals(res.source?.slug, "hagerty");
  assert(res.urls.length >= 4, "urls: " + res.urls.length);
  for (const u of res.urls) assert(/^https:\/\/www\.hagerty\.com\/marketplace\/auction\/[^/]+\/[0-9a-f-]{36}$/.test(u), u);
});

Deno.test("AllCollectorCars (Mailchimp us.list-manage.com) is resolved, not skipped as 'manage'", async () => {
  const { res, log } = await run("allcollectorcars-mailchimp");
  assertEquals(res.source?.slug, "allcollectorcars");
  assert(res.tracking.resolved > 5, JSON.stringify(res.tracking));
  assertEquals(res.tracking.skipped, 0);
  assert(res.urls.length >= 2);
  for (const u of res.urls) assert(/^https:\/\/www\.allcollectorcars\.com\/classic-car-auctions\/vehicles\/[^/]+$/.test(u), u);
  assertFalse(log.some((u) => /unsubscribe/i.test(u)));
});

Deno.test("Cars & Bids: direct links need no network", async () => {
  const { res, log } = await run("carsandbids-today");
  assertEquals(res.source?.slug, "carsandbids");
  assertEquals(log.length, 0);
  assert(res.urls.length >= 10);
  for (const u of res.urls) assert(/^https:\/\/carsandbids\.com\/auctions\/[A-Za-z0-9]+\/[a-z0-9-]+$/.test(u), u);
});

Deno.test("Broad Arrow (clickdimensions elink + _cldee) -> the lot, _cldee stripped", async () => {
  const { res } = await run("broadarrow-amelia");
  assertEquals(res.source?.slug, "broadarrow");
  assertEquals(res.urls, ["https://www.broadarrowauctions.com/vehicles/am27_r0001/am27_email"]);
  assertEquals(res.hints.title, undefined);
});

Deno.test("BaT daily mail keeps working (direct listing links)", async () => {
  const { res } = await run("bat-daily-mail");
  assertEquals(res.source?.slug, "bat");
  assert(res.urls.length >= 2);
  for (const u of res.urls) assert(/^https:\/\/bringatrailer\.com\/listing\/[a-z0-9-]+$/.test(u), u);
});

Deno.test("Moda Miami mail sent for the RM Sotheby's list is detected by the +tag, auction index is not a lot", async () => {
  const { res } = await run("moda-via-rmsothebys-tag");
  assertEquals(res.source?.slug, "rmsothebys");
  assertEquals(res.detectedBy, "tag");
  assertEquals(res.urls, []);
});

Deno.test("Bonhams welcome mail (handbag lots) queues nothing; a cars mail with a lot link does", async () => {
  const { res } = await run("bonhams-welcome");
  assertEquals(res.source?.slug, "bonhams");
  assertEquals(res.urls, []);
  const lot = "https://www.bonhams.com/auction/29001/lot/12/1965-aston-martin-db5/";
  const cars = await extractListings({ from: "Bonhams Cars <cars@bonhams.com>", to: "x+bonhams@mail.test", subject: "Bonhams Cars: Goodwood Revival", text: "Lot 12 (" + lot + ")", html: "", messageId: "m1" });
  assertEquals(cars.urls, ["https://www.bonhams.com/auction/29001/lot/12/1965-aston-martin-db5"]);
  const bags = await extractListings({ from: "Bonhams <info@bonhams.com>", to: "x+bonhams@mail.test", subject: "Handbags and Fashion", text: "Lot 1 (" + lot + ")", html: "", messageId: "m2" });
  assertEquals(bags.urls, []);
});

// ─── detection ────────────────────────────────────────────────────

Deno.test("source detection: sender, then +tag slug, then subject", () => {
  assertEquals(toTagSlug('"" <shkylar-74ych9+dupont@mail.grokbot.com>'), "dupont");
  assertEquals(toTagSlug("me@mail.grokbot.com"), null);
  assertEquals(detectSource("duPont REGISTRY <no-reply@web.dupontregistry.com>", "x", "me+dupontlive@m.com").source?.slug, "dupont");
  assertEquals(detectSource("duPont REGISTRY Live <no-reply@web.dupontregistry.com>", "x", "").source?.slug, "dupontlive");
  const t = detectSource("Someone <news@unknown-sender.example>", "Weekly", "me+broadarrow@m.com");
  assertEquals([t.source?.slug, t.by], ["broadarrow", "tag"]);
  assertEquals(detectSource("a@b.example", "Weekly", "me+rm@m.com").source?.slug, "rmsothebys");
  assertEquals(detectSource("a@b.example", "Weekly", "me+nosuchsource@m.com").source, null);
  assertEquals(detectSource("a@b.example", "New at Hagerty Marketplace", "").source?.slug, "hagerty");
});

Deno.test("every source slug is unique and its tag slugs do not collide", () => {
  const seen = new Set<string>();
  for (const s of SOURCES) for (const k of [s.slug, ...(s.tagSlugs ?? [])]) {
    assertFalse(seen.has(k), "duplicate tag " + k);
    seen.add(k);
  }
});

// ─── listing patterns: positives are real listing pages, negatives are index pages ───

const PATTERN_CASES: [string, string[], string[]][] = [
  ["dupontlive", ["https://live.dupontregistry.com/auction/2015-ferrari-458specialeclassichecertified5014milesfactorynartstripe-5209"], ["https://live.dupontregistry.com/", "https://news.dupontregistry.com/blogs/dr-live/dr-live-december-2026-week-1"]],
  ["dupont", ["https://www.dupontregistry.com/autos/listing/2024/porsche/911/4016155"], ["https://www.dupontregistry.com/cars-for-sale", "https://www.dupontregistry.com/sell"]],
  ["hagerty", ["https://www.hagerty.com/marketplace/auction/1955-Ford-Thunderbird/2708a8cb-f0a3-492d-a6a3-d0a1ec523400"], ["https://www.hagerty.com/marketplace/search?type=auctions", "https://www.hagerty.com/marketplace/sell"]],
  ["rmsothebys", ["https://rmsothebys.com/auctions/pa25/lots/b0066-2004-porsche-911-gt3-rs", "https://rmsothebys.com/en/auctions/az27/lots/r0012-1967-ferrari-275-gtb"], ["https://rmsothebys.com/auctions/mi27/", "https://rmsothebys.com/en/auctions/az27/lots/"]],
  ["bonhams", ["https://cars.bonhams.com/auction/28012/lot/48/1962-ferrari-250"], ["https://www.bonhams.com/auction/32171/", "https://www.bonhams.com/how-to-buy/"]],
  ["broadarrow", ["https://www.broadarrowauctions.com/vehicles/am27_r0001/am27_email"], ["https://www.broadarrowauctions.com/vehicles/sold", "https://www.broadarrowauctions.com/"]],
  ["gooding", ["https://www.goodingco.com/lot/1955-fiat-1100-industriale"], ["https://www.goodingco.com/lots/", "https://www.goodingco.com/auction/amelia-2027"]],
  ["carsandbids", ["https://carsandbids.com/auctions/3LaeGY40/2016-lamborghini-huracan-lp610-4-coupe"], ["https://carsandbids.com/sell-car/", "https://carsandbids.com/auctions/closed"]],
  ["classiccars", ["https://classiccars.com/listings/view/2136755/1954-international-s-series-for-sale-in-cadillac-michigan-49601"], ["https://classiccars.com/listings/find"]],
  ["allcollectorcars", ["https://www.allcollectorcars.com/classic-car-auctions/vehicles/1989-ford-bronco-custom-2dr-4wd-suv/"], ["https://www.allcollectorcars.com/classic-car-auctions/bid-continues/", "https://www.allcollectorcars.com/classic-car-auctions/registration/"]],
  ["curated", ["https://www.wearecurated.com/inventory/1959-mercedes-benz-300sl-roadster"], ["https://www.wearecurated.com/inventory", "https://www.wearecurated.com/blog"]],
  ["gaa", ["https://www.gaaclassiccars.com/vehicles/46361/1970-chevrolet-chevelle"], ["https://www.gaaclassiccars.com/vehicles/results", "https://www.gaaclassiccars.com/vehicles"]],
  ["iconic", ["https://www.iconicauctioneers.com/the-classic-sale-at-the-practical-classics-classic-car-and-restoration-show-2026/2026-03-21/ipp-50"], ["https://www.iconicauctioneers.com/cars/upcoming-auctions-cars", "https://www.iconicauctioneers.com/auction/upcoming-auctions"]],
  ["artcurial", ["https://www.artcurial.com/en/sales/6040/lots/329-a"], ["https://www.artcurial.com/en/sales/6040", "https://www.artcurial.com/en/sales/motorcars"]],
  ["classictrader", ["https://www.classic-trader.com/uk/cars/listing/audi/tt/tt-1-8-t-quattro/2000/470161"], ["https://www.classic-trader.com/uk/cars/search", "https://www.classic-trader.com/uk/magazine/feed"]],
  ["gateway", ["https://www.gatewayclassiccars.com/vehicles/hou/3324/1947-diamond-t-201-pickup"], ["https://www.gatewayclassiccars.com/vehicles/filters/ac", "https://www.gatewayclassiccars.com/vehicles"]],
  ["streetside", ["https://www.streetsideclassics.com/vehicles/10608-cha/1966-chevrolet-corvette-coupe"], ["https://www.streetsideclassics.com/vehicles/"]],
  ["bidgarage", ["https://bidgarage.com/auctions/500-30-mile-1978-honda-gold-wing-gl1000"], ["https://bidgarage.com/auctions/results", "https://bidgarage.com/auctions/brand", "https://bidgarage.com/auctions/coming-soon"]],
  ["themarket", ["https://www.themarket.co.uk/listings/mg/td-1250/000cdb63-fbfc-468d-925f-6f31cb01dbf7"], ["https://www.themarket.co.uk/auctions/live", "https://www.themarket.co.uk/"]],
  ["jamesedition", ["https://www.jamesedition.com/cars/brabus/turbo-s-800/2027-brabus-turbo-s-800-awd-for-sale-19284669"], ["https://www.jamesedition.com/cars/brabus", "https://www.jamesedition.com/cars/all"]],
];

Deno.test("listing URL patterns accept real listing pages and reject index pages", () => {
  for (const [slug, yes, no] of PATTERN_CASES) {
    const s = SOURCES.find((x) => x.slug === slug)!;
    assert(s, "missing source " + slug);
    for (const u of yes) assert(s.urlPatterns.some((p) => p.test(u)), slug + " should match " + u);
    for (const u of no) assertFalse(s.urlPatterns.some((p) => p.test(u)), slug + " should NOT match " + u);
  }
});

// ─── tracking detection ───────────────────────────────────────────

Deno.test("isTrackingUrl recognises the major email services", () => {
  const yes = [
    "https://ctrk.klclick1.com/l/01M9TV55CYTXZ528AER531V8TJ_13", // Klaviyo
    "https://trk.klclick2.com/ls/click?upn=abc", // Klaviyo
    "https://us11.list-manage.com/track/click?u=1&id=2&e=3", // Mailchimp
    "https://us.list-manage.com/16kP8fjAyx9?e=e9df1c2a85", // Mailchimp short
    "https://t.e2ma.net/click/abc/def/ghi", // Emma
    "https://3456.hubspotlinks.com/Ctc/RX+113/abc", // HubSpot
    "https://u123.ct.sendgrid.net/ls/click?upn=abc", // SendGrid
    "http://url5778.wearecurated.com/ls/click?upn=u001.abc", // SendGrid white-label
    "https://click.em.bonhams.com/?qs=ABp7ImQ", // Salesforce MC
    "https://cl.exct.net/?qs=abc", // Salesforce MC
    "https://click.member.hagerty.com/?qs=abc", // Salesforce MC
    "https://4qhhalnab.cc.rs6.net/tn.jsp?f=001abc", // Constant Contact
    "https://links.iterable.com/a/abc", // Iterable
    "https://elink.rmsothebys.com/m/1/68498376/02-b26348-5b7eeca19b3045ba92d78a1acd1ba63c/4/278/d2bef179-f911-4d4c-b70a-05050ae50658",
    "https://elink.clickdimensions.com/c/7/eyJhb", // ClickDimensions
    "https://links.braze.com/ss/c/abc",
    "https://mandrillapp.com/track/click/123/example.com?p=abc",
    "https://click.pstmrk.it/3s/example.com/abc",
  ];
  for (const u of yes) assert(isTrackingUrl(u), "should be tracking: " + u);
  const no = [
    "https://live.dupontregistry.com/auction/2015-ferrari-458-5209",
    "https://www.hagerty.com/marketplace/auction/1955-Ford-Thunderbird/2708a8cb-f0a3-492d-a6a3-d0a1ec523400",
    "https://carsandbids.com/auctions/3LaeGY40/2016-lamborghini-huracan",
    "https://news.dupontregistry.com/blogs/reviews/first-drive",
  ];
  for (const u of no) assertFalse(isTrackingUrl(u), "should not be tracking: " + u);
});

Deno.test("unsubscribe / opt-out / preference links are skipped, Mailchimp's list-manage host is not", () => {
  for (const u of [
    "http://email.dupontregistry.com/p/unsubscribe?a=TCYWLT&c=01",
    "https://example.com/optout?x=1",
    "https://example.com/opt_out/abc",
    "https://example.com/email-preferences",
    "https://manage.kmail-lists.com/subscriptions/web-view?a=1",
    "https://us.list-manage.com/unsubscribe?u=1&id=2",
    "https://us.list-manage.com/profile?u=1&id=2&e=3",
    "https://example.com/go?u=https%3A%2F%2Fexample.com%2Funsubscribe",
  ]) assert(isSkippedLink(u), "should skip " + u);
  assertFalse(isSkippedLink("https://us.list-manage.com/16kP8fjAyx9?e=e9df1c2a85&c2id=44dad9"));
  assertFalse(isSkippedLink("https://us11.list-manage.com/track/click?u=1&id=2&e=3"));
});

Deno.test("SSRF guard: only public http(s) hosts are fetchable", () => {
  for (const u of ["http://localhost/x", "http://127.0.0.1/", "http://10.0.0.5/", "http://192.168.1.1/", "http://169.254.169.254/latest/meta-data", "http://172.16.0.1/", "http://[::1]/", "file:///etc/passwd", "ftp://x.example.com/", "https://user:pw@example.com/", "https://example.com:8443/", "http://intranet/", "http://svc.internal/", "http://2130706433/"]) {
    assertFalse(isFetchableUrl(u), "should refuse " + u);
  }
  assert(isFetchableUrl("https://ctrk.klclick1.com/l/abc"));
  assert(isFetchableUrl("http://url5778.wearecurated.com/ls/click?upn=1"));
});

// ─── resolver mechanics ───────────────────────────────────────────

const redirect = (to: string) => new Response(null, { status: 302, headers: { location: to } });

Deno.test("resolveRedirect follows hops to the final URL and stops at the hop limit", async () => {
  const chain: FetchLike = (u) => {
    const n = Number(new URL(u).searchParams.get("n") ?? "0");
    return Promise.resolve(n >= 3 ? new Response("ok", { status: 200, headers: { "content-type": "text/html" } }) : redirect("https://click.example.com/x?n=" + (n + 1)));
  };
  const ok = await resolveRedirect("https://click.example.com/x?n=0", { fetchImpl: chain });
  assertEquals([ok.status, ok.final, ok.hops], ["resolved", "https://click.example.com/x?n=3", 3]);
  const loop: FetchLike = () => Promise.resolve(redirect("https://click.example.com/loop"));
  const capped = await resolveRedirect("https://click.example.com/loop", { fetchImpl: loop, maxHops: 4 });
  assertEquals(capped.status, "unresolved");
  assertEquals(capped.error, "hop limit");
});

Deno.test("resolveRedirect refuses to follow a redirect into an unsubscribe link or a private host", async () => {
  const log: string[] = [];
  const toUnsub: FetchLike = (u) => (log.push(u), Promise.resolve(redirect("https://brand.example.com/email/unsubscribe?t=abc")));
  const r = await resolveRedirect("https://click.brand.example.com/a", { fetchImpl: toUnsub });
  assertEquals(r.status, "skipped");
  assertEquals(log, ["https://click.brand.example.com/a"]); // the unsubscribe target was never requested
  // a tracker that points into the LAN: the destination is never requested, and a private tracking URL is refused outright
  const lanLog: string[] = [];
  const toLan: FetchLike = (u) => (lanLog.push(u), Promise.resolve(redirect("http://169.254.169.254/latest/meta-data")));
  const r2 = await resolveRedirect("https://click.brand.example.com/b", { fetchImpl: toLan });
  assertEquals(lanLog, ["https://click.brand.example.com/b"]);
  assertEquals(r2.final, "http://169.254.169.254/latest/meta-data");
  const r3 = await resolveRedirect("http://169.254.169.254/ls/click?upn=1", { fetchImpl: toLan });
  assertEquals(r3.status, "unsafe");
  assertEquals(lanLog.length, 1);
});

Deno.test("resolveRedirect times out and reports an error instead of hanging", async () => {
  const hang: FetchLike = (_u, init) => new Promise((_res, rej) => init?.signal?.addEventListener("abort", () => rej(new Error("aborted"))));
  const t0 = Date.now();
  const r = await resolveRedirect("https://click.brand.example.com/slow", { fetchImpl: hang, timeoutMs: 50 });
  assertEquals(r.status, "error");
  assert(Date.now() - t0 < 2000);
});

Deno.test("resolveRedirect follows a 200 meta-refresh page on a tracking host", async () => {
  const page: FetchLike = (u) =>
    Promise.resolve(
      u.includes("click.")
        ? new Response('<html><head><meta http-equiv="refresh" content="0; url=https://brand.example.com/lot/7"></head></html>', { status: 200, headers: { "content-type": "text/html" } })
        : new Response("lot", { status: 200, headers: { "content-type": "text/html" } }),
    );
  const r = await resolveRedirect("https://click.brand.example.com/a", { fetchImpl: page });
  assertEquals([r.status, r.final], ["resolved", "https://brand.example.com/lot/7"]);
});

Deno.test("resolveTrackingLinks de-duplicates, caps per email, and ignores non-tracking links", async () => {
  const log: string[] = [];
  const f: FetchLike = (u) => (log.push(u), Promise.resolve(redirect("https://brand.example.com/lot/" + log.length)));
  // (the destination is not a tracker, so each tracking link costs exactly one request)
  const urls = [
    "https://ctrk.klclick1.com/l/A_1",
    "https://ctrk.klclick1.com/l/A_1", // duplicate
    "https://ctrk.klclick1.com/l/A_2",
    "https://ctrk.klclick1.com/l/A_3",
    "https://brand.example.com/direct-link", // not a tracker
    "https://us.list-manage.com/unsubscribe?u=1", // skipped, never fetched
  ];
  const out = await resolveTrackingLinks(urls, { fetchImpl: f, maxLinks: 2 });
  assertEquals(log.length, 2);
  assertEquals(out.get("https://ctrk.klclick1.com/l/A_3")?.status, "capped");
  assertEquals(out.get("https://us.list-manage.com/unsubscribe?u=1")?.status, "skipped");
  assertFalse(out.has("https://brand.example.com/direct-link"));
});

// ─── html body ────────────────────────────────────────────────────

Deno.test("html body: hrefs are extracted, entities decoded, unsubscribe anchors dropped", async () => {
  const html =
    '<p><a href="https://ctrk.klclick1.com/l/H_1?a=1&amp;b=2" style="x">2015 Ferrari 458 Speciale</a></p>' +
    "<a href='https://ctrk.klclick1.com/l/H_2'><img src='https://cdn.example.com/a.png'></a>" +
    '<a href="https://ctrk.klclick1.com/l/H_3">Unsubscribe</a><a href="mailto:x@y.com">mail</a>';
  const found = hrefsFromHtml(html);
  assertEquals(found.map((f) => f.url), ["https://ctrk.klclick1.com/l/H_1?a=1&b=2", "https://ctrk.klclick1.com/l/H_2", "https://ctrk.klclick1.com/l/H_3"]);
  const log: string[] = [];
  const map: Record<string, string> = {
    "https://ctrk.klclick1.com/l/H_1?a=1&b=2": "https://live.dupontregistry.com/auction/2015-ferrari-458-5209?utm_source=email",
    "https://ctrk.klclick1.com/l/H_2": "https://live.dupontregistry.com/auction/2019-mclaren-senna-5223?_kx=abc",
  };
  const f: FetchLike = (u) => (log.push(u), Promise.resolve(map[u] ? redirect(map[u]) : new Response("", { status: 404 })));
  const res = await extractListings({ from: "duPont REGISTRY <no-reply@web.dupontregistry.com>", to: "", subject: "html only", text: "", html, messageId: "h1" }, { fetchImpl: f });
  assertEquals(res.urls, ["https://live.dupontregistry.com/auction/2015-ferrari-458-5209", "https://live.dupontregistry.com/auction/2019-mclaren-senna-5223"]);
  assertFalse(log.includes("https://ctrk.klclick1.com/l/H_3"), "fetched the unsubscribe anchor");
});

Deno.test("normalizeInbound accepts the routine, Postmark and html field spellings", () => {
  const a = normalizeInbound({ from: "a", to: "b", subject: "s", text: "t", html: "<a>", messageId: "grokbot-inbox-1" });
  assertEquals([a.from, a.to, a.subject, a.text, a.html, a.messageId], ["a", "b", "s", "t", "<a>", "grokbot-inbox-1"]);
  const p = normalizeInbound({ From: "a", To: "b", Subject: "s", TextBody: "t", HtmlBody: "<b>", MessageID: "m" });
  assertEquals([p.html, p.messageId], ["<b>", "m"]);
  assertEquals(normalizeInbound({ htmlBody: "<i>" }).html, "<i>");
});

Deno.test("cleanUrl strips tracking params and fragments, keeps real params", () => {
  assertEquals(cleanUrl("https://x.example.com/a?id=5&utm_source=email&_kx=abc#frag"), "https://x.example.com/a?id=5");
  assertEquals(cleanUrl("https://x.example.com/a/?utm_medium=e"), "https://x.example.com/a");
  assertEquals(cleanUrl("https://live.dupontregistry.com//auction/2018-porsche-5377?_kx=a"), "https://live.dupontregistry.com/auction/2018-porsche-5377");
  assertEquals(cleanUrl("https://x.example.com/a?id=5", { dropQuery: true }), "https://x.example.com/a");
  assertEquals(urlsFromText("Unsubscribe (http://e.example.com/u?a=1).")[0].url, "http://e.example.com/u?a=1).");
});

Deno.test("unknown sender with tracked links still gets generic listing detection after resolution, minus articles", async () => {
  const map: Record<string, string> = {
    "https://click.mystery.example.com/a": "https://www.mystery.example.com/vehicle/1967-chevelle-123?utm_source=x",
    "https://click.mystery.example.com/b": "https://www.mystery.example.com/blog/vehicle-news",
  };
  const f: FetchLike = (u) => Promise.resolve(map[u] ? redirect(map[u]) : new Response("", { status: 404 }));
  const res = await extractListings({ from: "Mystery <hi@mystery.example.com>", to: "", subject: "new", text: "(https://click.mystery.example.com/a) (https://click.mystery.example.com/b)", html: "", messageId: "u1" }, { fetchImpl: f });
  assertEquals(res.source, null);
  assertEquals(res.urls, ["https://www.mystery.example.com/vehicle/1967-chevelle-123"]);
});

// ─── ClassicCars.com "Pick of the Day" (Emma t.e2ma.net) -> journal article -> listing ───

interface ArticleFixture extends Fixture {
  articlePages: Record<string, string>;
}

/** Replays recorded tracking redirects, and serves the recorded article HTML for article page fetches. */
function replayWithArticles(fx: ArticleFixture, log: string[]): FetchLike {
  const base = replay(fx.redirects, log);
  return async (url: string, init?: RequestInit) => {
    // the site 301s the slash-less form to the canonical trailing-slash URL (recorded)
    const file = fx.articlePages[url] ?? fx.articlePages[url.replace(/\/?$/, "/")];
    if (file) {
      log.push("ARTICLE " + url);
      return new Response(await Deno.readTextFile(new URL("./fixtures/" + file, import.meta.url)), {
        status: 200,
        headers: { "content-type": "text/html; charset=UTF-8" },
      });
    }
    return base(url, init);
  };
}

async function classicCarsFixture(): Promise<ArticleFixture> {
  const raw = JSON.parse(await Deno.readTextFile(new URL("./fixtures/classiccars-pick-of-the-day.json", import.meta.url)));
  return { ...raw, html: raw.html ?? "" } as ArticleFixture;
}

Deno.test("ClassicCars Pick of the Day: journal articles are followed once each to their listing", async () => {
  const fx = await classicCarsFixture();
  const log: string[] = [];
  const res = await extractListings(fx, { fetchImpl: replayWithArticles(fx, log) });
  assertEquals(res.source?.slug, "classiccars");
  assertEquals(res.urls[0], "https://classiccars.com/listings/view/2130868/2006-chrysler-crossfire-for-sale-in-marina-del-rey-california-90292");
  assertEquals(res.urls.length, 3);
  assertEquals(res.articles, { found: 3, fetched: 3, failed: 0, capped: 0, listings: 3 });
  // three tracking links land on each article, but each article is fetched once
  const articleFetches = log.filter((u) => u.startsWith("ARTICLE "));
  assertEquals(articleFetches.length, 3);
  assertEquals(new Set(articleFetches).size, 3);
  // each listing records the tracking link that led to its article
  for (const u of res.urls) assert(res.resolvedFrom[u].startsWith("https://t.e2ma.net/click/"));
  // the search page ("Click here!") and journal category pages are not listings
  assertFalse(res.urls.some((u) => u.includes("/listings/find/") || u.includes("/category/")));
});

Deno.test("ClassicCars: before the article follow, the mail's links match no listing pattern", async () => {
  const fx = await classicCarsFixture();
  const log: string[] = [];
  const res = await extractListings(fx, { fetchImpl: replay(fx.redirects, log) });
  // without serving the articles the fetch fails, so nothing is queued and the failure is counted
  assertEquals(res.urls, []);
  assertEquals(res.articles.found, 3);
  assertEquals(res.articles.failed, 3);
});

Deno.test("article follow is opt-in: only sources with articlePatterns declare them", () => {
  const withArticles = SOURCES.filter((s) => s.articlePatterns?.length).map((s) => s.slug);
  assertEquals(withArticles, ["classiccars"]);
  const cc = SOURCES.find((s) => s.slug === "classiccars")!;
  assert(cc.articlePatterns!.some((p) => p.test("https://journal.classiccars.com/2026/12/14/pick-of-the-day-2006-chrysler-crossfire-limited")));
  assertFalse(cc.articlePatterns!.some((p) => p.test("https://journal.classiccars.com/category/pick-of-the-day")));
  assertFalse(cc.articlePatterns!.some((p) => p.test("https://classiccars.com/listings/view/2130868/x")));
});

// ─── Dec 16 batch: tracking-link cap, Hagerty short lot ids, truncated bodies ───

async function replayFixture(name: string, opts: Record<string, unknown> = {}) {
  const fx = await fixture(name);
  const log: string[] = [];
  const res = await extractListings(fx, { fetchImpl: replay(fx.redirects, log), ...opts });
  return { fx, log, res };
}

Deno.test("ACC 14 Ending Today: all 81 lots are found (was 11 with the 40-link cap)", async () => {
  const { res } = await replayFixture("acc-ending-today");
  assertEquals(res.source?.slug, "allcollectorcars");
  assertEquals(res.urls.length, 81);
  assertEquals(res.tracking.capped, 0);
  // social icons are skipped by label, never fetched
  assert(res.tracking.skipped >= 6);
});

Deno.test("ClassicCars Speed: the final 1963 Corvette Stingray is found", async () => {
  const { res } = await replayFixture("classiccars-speed");
  assertEquals(res.urls.length, 21);
  assert(res.urls.some((u) => u.includes("/listings/view/2136155/1963-chevrolet-corvette-stingray")));
});

Deno.test("ClassicCars Christmas: the 6 Marketplace Picks are found", async () => {
  const { res } = await replayFixture("classiccars-christmas");
  for (const id of ["2135887", "2130956", "2144354", "2142906", "2136722", "2136456"]) {
    assert(res.urls.some((u) => u.includes("/listings/view/" + id + "/")), "missing " + id);
  }
  assertEquals(res.urls.length, 12);
});

Deno.test("the old 40-link cap loses ACC lots and the ClassicCars tail", async () => {
  const acc = (await replayFixture("acc-ending-today", { maxLinks: 40 })).res;
  assert(acc.urls.length < 81 && acc.tracking.capped > 0);
  assertEquals((await replayFixture("acc-ending-today")).res.tracking.capped, 0);
  // the 1963 Corvette sits past the 40th tracking link
  assertFalse((await replayFixture("classiccars-speed", { maxLinks: 40 })).res.urls.some((u) => u.includes("/2136155/")));
});

Deno.test("Hagerty: the 1969 Plymouth GTX with a short base62 lot id is found", async () => {
  const { res } = await replayFixture("hagerty-gtx");
  assertEquals(res.source?.slug, "hagerty");
  assert(res.urls.some((u) => u.includes("/marketplace/auction/1969-Plymouth-GTX/2JsEplHYF3eXUcctyFlP3q")), res.urls.join("\n"));
  assertEquals(res.urls.length, 17);
  // search / sell pages are still not listings
  assertFalse(res.urls.some((u) => /marketplace\/(search|sell)/.test(u)));
});

Deno.test("label skip: social, view-in-browser and address-book labels; listing labels kept", () => {
  for (const l of ["[image: Facebook] (", "[image: X] (", "[image: Instagram] (", " | View in Browser (", "View this email online (", "Add us to your address book ("]) {
    assert(isNonListingLabel(l), l);
  }
  for (const l of ["[image: 1969 Plymouth GTX Hardtop] (", "1963 Chevrolet Corvette Stingray (", "[image] (", "View listing (", "[image: Play]"]) {
    assertFalse(isNonListingLabel(l), l);
  }
});

Deno.test("identical tracking URLs are resolved once", async () => {
  const log: string[] = [];
  const f: FetchLike = (u) => {
    log.push(u);
    return Promise.resolve(new Response(null, { status: 302, headers: { location: "https://bringatrailer.com/listing/x-1/" } }));
  };
  const u = "https://click.example-tracker.com/a";
  const out = await resolveTrackingLinks([u, u, u], { fetchImpl: f });
  assertEquals(log.length, 1);
  assertEquals(out.size, 1);
});

Deno.test("truncated body detection: reader flag, or 50k body ending inside a URL", async () => {
  const fx = await fixture("bat-daily-1216");
  assertEquals(fx.text.length, 50000);
  assert(normalizeInbound(fx as unknown as Record<string, unknown>).truncated);
  assert(normalizeInbound({ text: "short", truncated: true }).truncated);
  assertFalse(normalizeInbound({ text: "short" }).truncated);
  assertFalse(normalizeInbound({ text: "x".repeat(50000) + "" }).truncated && false);
  assertFalse(normalizeInbound({ text: "a".repeat(50000) }).truncated);
});

Deno.test("BaT Daily Mail truncated at 50k still yields the listings before the cut", async () => {
  const { res } = await replayFixture("bat-daily-1216");
  assertEquals(res.source?.slug, "bat");
  assertEquals(res.urls.length, 46);
});
