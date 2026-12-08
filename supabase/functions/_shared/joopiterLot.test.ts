import { assertEquals, assert } from 'jsr:@std/assert@1';
import {
  canonicalJoopiterUrl, flightText, lotPhase, parseAuctionIndex, parseAuctionPage, parseLotPage, parseOdometer, sitemapAuctionSlugs, splitTitle,
} from './joopiterLot.ts';

const fx = (name: string) => Deno.readTextFileSync(new URL(`../extract-joopiter/fixtures/${name}`, import.meta.url));
// A page is its flight text wrapped in the push calls the browser would run.
const asHtml = (flight: string) => `<html><script>self.__next_f.push([1,${JSON.stringify(flight)}])</script></html>`;

Deno.test('flightText decodes pushed chunks', () => {
  assertEquals(flightText('<script>self.__next_f.push([1,"a:1\\nb:\\"x\\""])</script><script>self.__next_f.push([1,"\\nc:2"])</script>'), 'a:1\nb:"x"\nc:2');
});

Deno.test('canonicalJoopiterUrl drops utm/fbclid and trailing slash, refuses other hosts', () => {
  assertEquals(
    canonicalJoopiterUrl('https://www.joopiter.com/auctions/icons-rare-and-extraordinary-automobiles/?utm_source=facebook&fbclid=IwVERDUAWE4Hx#lots'),
    'https://www.joopiter.com/auctions/icons-rare-and-extraordinary-automobiles',
  );
  assertEquals(canonicalJoopiterUrl('https://evil.example/auctions/x'), null);
});

Deno.test('splitTitle strips the celebrity prefix before the model year', () => {
  assertEquals(splitTitle('Mike Tyson 1996 Lamborghini Diablo VT Roadster'), { year: 1996, rest: 'Lamborghini Diablo VT Roadster' });
  assertEquals(splitTitle('Pharrell Williams 2008 Mercedes-Benz SLR McLaren Roadster'), { year: 2008, rest: 'Mercedes-Benz SLR McLaren Roadster' });
});

Deno.test('parseOdometer keeps the unit the house stated first', () => {
  assertEquals(parseOdometer('32,244 km (approximately 20,036 miles), confirmed by CURATED, November 2026'), { value: 32244, unit: 'km' });
  assertEquals(parseOdometer('2,651 miles, confirmed by CURATED, November 2026'), { value: 2651, unit: 'mi' });
  assertEquals(parseOdometer('n/a'), null);
});

Deno.test('auction index lists current and upcoming sales', () => {
  const idx = parseAuctionIndex(asHtml(fx('auctions_index.flight.txt')));
  const icons = idx.find((a) => a.slug === 'icons-rare-and-extraordinary-automobiles');
  assertEquals(icons?.endDate, '2026-12-08T20:00:00.000-05:00');
  assert(idx.some((a) => a.slug === 'icons-upcoming'), 'future car sale placeholder is listed');
});

Deno.test('sitemapAuctionSlugs reads sale slugs, not lots', () => {
  const xml = '<loc>https://www.joopiter.com/auctions/a-sale</loc><loc>https://www.joopiter.com/auctions/a-sale/a-lot</loc><loc>https://www.joopiter.com/ko/auctions/a-sale</loc>';
  assertEquals(sitemapAuctionSlugs(xml), ['a-sale']);
});

Deno.test('Icons auction page: six Vehicle lots with estimates and basta ids', () => {
  const page = parseAuctionPage(asHtml(fx('auction_icons.flight.txt')), 'icons-rare-and-extraordinary-automobiles');
  assertEquals(page.name, 'ICONS: Rare and Extraordinary Automobiles');
  assertEquals(page.endDate, '2026-12-08T20:00:00.000-05:00');
  assertEquals(page.lots.length, 6);
  const tyson = page.lots[0];
  assertEquals([tyson.lotNumber, tyson.estimateLow, tyson.estimateHigh, tyson.buyersPremiumPct], [1, 650000, 850000, 25]);
  assertEquals(tyson.url, 'https://www.joopiter.com/auctions/icons-rare-and-extraordinary-automobiles/lamborghini-mike-tyson-1996-lamborghini-diablo-vt-roadster');
  assertEquals(tyson.bastaItemId, '228a289a-a53e-4c34-8fcc-cfc6b5f12f2d');
});

Deno.test('closed single-lot sale: the Shopify product is the lot, status and page price are read, not trusted', () => {
  const page = parseAuctionPage(asHtml(fx('auction_jordan_closed.flight.txt')), 'driven-to-greatness-michael-jordan-ferrari');
  assertEquals(page.lots.length, 1);
  const l = page.lots[0];
  assertEquals([l.lotStatus, l.estimateLow, l.estimateHigh, l.hideFinalPrice], ['CLOSED_SOLD', 700000, 1300000, false]);
  assertEquals(l.slug, '1997-ferrari-550-maranello');
});

Deno.test('lot page 512 TR: identity, specs, gallery and live bidding state', () => {
  const ref = parseAuctionPage(asHtml(fx('auction_icons.flight.txt')), 'icons-rare-and-extraordinary-automobiles').lots.find((l) => l.lotNumber === 4)!;
  const lot = parseLotPage(asHtml(fx('lot_512tr.flight.txt')), ref);
  assertEquals([lot.year, lot.make, lot.model, lot.vin], [1992, 'Ferrari', '512 TR', 'ZFFLG40A8N0091682']);
  assertEquals(lot.odometer, { value: 2651, unit: 'mi' });
  assertEquals(lot.exteriorColor, 'Rosso Corsa');
  assertEquals(lot.transmission, 'Five-speed manual');
  assertEquals(lot.consignor, 'CURATED');
  assert(lot.images.length >= 40 && lot.images.every((u) => !u.includes('?')), 'gallery urls are bare ctfassets urls');
  assertEquals(new Set(lot.images).size, lot.images.length);
  assert((lot.description ?? '').length > 200);
  assertEquals(lot.currentBidUsd, null); // no bids on this lot yet
  assertEquals(lot.bids.length, 0);
  assertEquals(lot.sourceRef.bidding, 'basta_presubscription');
});

Deno.test('lot page SLR: VIN present, bids are in dollars (cents / 100) and only this lot\'s', () => {
  const ref = parseAuctionPage(asHtml(fx('auction_icons.flight.txt')), 'icons-rare-and-extraordinary-automobiles').lots.find((l) => l.lotNumber === 3)!;
  const lot = parseLotPage(asHtml(fx('lot_slr.flight.txt')), ref);
  assertEquals([lot.year, lot.make, lot.model, lot.vin], [2008, 'Mercedes-Benz', 'SLR McLaren Roadster', 'WDDAK76F18M001655']);
  assertEquals(lot.currentBidUsd, 400000);
  assertEquals(lot.bids.length, 6);
  assert(lot.bids.every((b) => b.amountUsd % 1000 === 0 && b.amountUsd <= 400000));
  assertEquals(lot.openDate, '2026-11-19T17:00:00Z');
  assert(lot.uniqueBidders >= 2);
});

Deno.test('lotPhase from the page clocks and house status', () => {
  const l = { lotStatus: null, openDate: '2026-11-19T17:00:00Z', closeDate: '2026-12-09T01:06:00Z' };
  assertEquals(lotPhase(l, new Date('2026-11-01T00:00:00Z')), 'upcoming');
  assertEquals(lotPhase(l, new Date('2026-12-08T13:00:00Z')), 'live');
  assertEquals(lotPhase(l, new Date('2026-12-09T02:00:00Z')), 'ended');
  assertEquals(lotPhase({ ...l, lotStatus: 'CLOSED_SOLD' }, new Date('2026-12-08T13:00:00Z')), 'sold');
});
