import { assertEquals, assert } from 'jsr:@std/assert@1';
import {
  applyBastaListing, bastaLotStatus, canonicalJoopiterUrl, flightText, isCarLotRef, lotPhase, parseAuctionIndex, parseAuctionPage, parseBastaItem, parseLotPage, parseOdometer, sitemapAuctionSlugs, sitemapStorySlugs, splitTitle,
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
  assertEquals(l.featuredImage?.startsWith('https://cdn.shopify.com/') && !l.featuredImage.includes('?'), true);
  const lot = parseLotPage(asHtml(fx('auction_jordan_closed.flight.txt')), l);
  assertEquals(lot.images, [l.featuredImage]); // a closed single-lot page has no gallery: the one image it states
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

// Closed multi-lot pages, saved from the live Icons sale after its close (2026-12-09 01:xx UTC): Basta states the close on the lot page.
Deno.test('closed lot page, reserve MET: status ITEM_CLOSED + MET is sold, finalPrice and the WON bid are read in dollars', () => {
  const ref = parseAuctionPage(asHtml(fx('auction_icons_closed.flight.txt')), 'icons-rare-and-extraordinary-automobiles').lots.find((l) => l.lotNumber === 1)!;
  assertEquals(ref.lotStatus, null); // the Contentful lot carries no status; the lot page does
  const lot = parseLotPage(asHtml(fx('lot_tyson_closed_sold.flight.txt')), ref);
  assertEquals(lot.lotStatus, 'CLOSED_SOLD');
  assertEquals(lot.house, { itemStatus: 'ITEM_CLOSED', reserveStatus: 'MET', finalPriceUsd: 700000, wonBidUsd: 700000, wonBidCount: 1 });
  assertEquals([lot.bids.length, lot.currentBidUsd, lot.closeDate], [13, 700000, '2026-12-09T01:03:07Z']);
  assertEquals(lotPhase(lot, new Date('2026-12-09T12:00:00Z')), 'sold');
});

Deno.test('closed lot page, reserve NOT_MET: ITEM_CLOSED + NOT_MET is unsold, no final price, top bid in the ledger', () => {
  const ref = parseAuctionPage(asHtml(fx('auction_icons_closed.flight.txt')), 'icons-rare-and-extraordinary-automobiles').lots.find((l) => l.lotNumber === 2)!;
  const lot = parseLotPage(asHtml(fx('lot_foreman_closed_unsold.flight.txt')), ref);
  assertEquals(lot.lotStatus, 'CLOSED_UNSOLD');
  assertEquals(lot.house, { itemStatus: 'ITEM_CLOSED', reserveStatus: 'NOT_MET', finalPriceUsd: null, wonBidUsd: null, wonBidCount: 0 });
  assertEquals([lot.bids.length, lot.currentBidUsd, Math.max(...lot.bids.map((b) => b.amountUsd))], [7, 650000, 650000]);
  assertEquals(lotPhase(lot, new Date('2026-12-09T12:00:00Z')), 'unsold');
});

Deno.test('Basta status that is not a close, or another lot\'s record, never states an outcome', () => {
  const ref = parseAuctionPage(asHtml(fx('auction_icons_closed.flight.txt')), 'icons-rare-and-extraordinary-automobiles').lots.find((l) => l.lotNumber === 1)!;
  const flight = fx('lot_tyson_closed_sold.flight.txt');
  const html = asHtml(flight);
  assertEquals(parseLotPage(asHtml(flight.replace('"status":"ITEM_CLOSED"', '"status":"ITEM_OPEN"')), ref).lotStatus, null);
  assertEquals(parseLotPage(asHtml(flight.replace('"reserveStatus":"MET"', '"reserveStatus":"NO_RESERVE"')), ref).lotStatus, null);
  assertEquals(bastaLotStatus({ itemStatus: 'ITEM_CLOSED', reserveStatus: 'NOT_MET' }), 'CLOSED_UNSOLD');
  assertEquals(bastaLotStatus(null), null);
  const other = parseLotPage(html, { ...ref, bastaItemId: 'some-other-item' });
  assertEquals([other.house, other.lotStatus], [null, null]);
});

Deno.test('sitemapStorySlugs reads story slugs: the only sitemap trace of a sale the house leaves out of /auctions', () => {
  const xml = '<loc>https://www.joopiter.com/stories/clutch-2-ferraris</loc><loc>https://www.joopiter.com/ko/stories/clutch-2-ferraris</loc><loc>https://www.joopiter.com/auctions/a-sale</loc>';
  assertEquals(sitemapStorySlugs(xml), ['clutch-2-ferraris']);
});

Deno.test('isCarLotRef: Vehicle type, or a marque brand with a model year; never marque-branded memorabilia', () => {
  const ref = (name: string, brand: string | null, productType: string | null) => ({ name, brand, productType });
  assertEquals(isCarLotRef(ref('2022 Ferrari 812 Competizione', 'FERRARI', 'Collectibles')), true);
  assertEquals(isCarLotRef(ref('1992 Ferrari 512 TR', 'FERRARI', 'Vehicle')), true);
  assertEquals(isCarLotRef(ref('Mike Tyson 1996 Lamborghini Diablo VT Roadster', 'LAMBORGHINI', 'Collectibles')), true);
  assertEquals(isCarLotRef(ref('2014 Kimi Räikkönen Signed & Worn Scuderia Ferrari Formula 1 Helmet', 'FERRARI', 'Collectibles')), false);
  assertEquals(isCarLotRef(ref('2005 Michael Schumacher Signed RF1 Replica Scuderia Ferrari Helmet', 'FERRARI', null)), false);
  assertEquals(isCarLotRef(ref('Hasami Jaguar', 'JAGUAR', 'Collectibles')), false);
  assertEquals(isCarLotRef(ref('2015 Fernando Alonso McLaren-Honda MP4-30 Formula 1 Show Car', 'Joopiter', 'Collectibles')), false);
});

Deno.test('Clutch: 2 Ferraris (not in /auctions or the sitemap, filed as Collectibles): both private-sale lots are read as car lots', () => {
  const page = parseAuctionPage(asHtml(fx('auction_clutch_2_ferraris.flight.txt')), 'clutch-2-ferraris');
  assertEquals(page.name, 'Clutch: 2 Ferraris');
  assertEquals(page.bastaSaleId, '1da6abf33a-7887980000030008');
  assertEquals(page.lots.map((l) => [l.lotNumber, l.name, l.isPrivateSale, l.productType]), [[1, '2022 Ferrari 812 Competizione', true, 'Collectibles'], [2, '2015 Ferrari 458 Speciale A', true, 'Collectibles']]);
  assertEquals(page.lots[0].bastaSaleId, '1da6abf33a-7887980000030008');
  assertEquals([page.lots[0].estimateLow, page.lots[0].estimateHigh], [2500000, 3500000]);
});

Deno.test('private-sale lot: no phase from the page alone; listed only while Basta holds the item open', () => {
  const page = parseAuctionPage(asHtml(fx('auction_clutch_2_ferraris.flight.txt')), 'clutch-2-ferraris');
  const lot = parseLotPage(asHtml(fx('lot_812_competizione_private.flight.txt')), page.lots[0]);
  assertEquals([lot.year, lot.make, lot.model, lot.isPrivateSale, lot.house], [2022, 'Ferrari', '812 Competizione', true, null]);
  assert((lot.description ?? '').includes('Nero Daytona'));
  const now = new Date('2026-12-09T15:00:00Z');
  assertEquals(lotPhase(lot, now), null);
  const open = parseBastaItem({ data: { saleItem: { status: 'ITEM_OPEN', reserveStatus: 'NOT_MET', totalBids: 0, dates: { openDate: '2026-05-12T14:00:00Z', closingEnd: '2026-12-31T13:02:00Z' } } } });
  assertEquals(open, { itemStatus: 'ITEM_OPEN', reserveStatus: 'NOT_MET', openDate: '2026-05-12T14:00:00Z', closingEnd: '2026-12-31T13:02:00Z', totalBids: 0 });
  const listed = applyBastaListing(lot, open);
  assertEquals(lotPhase(listed, now), 'listed');
  assertEquals([listed.openDate, listed.closeDate, listed.sourceRef.bidding], ['2026-05-12T14:00:00Z', null, 'basta_public_api']);
  // closed in Basta, or unreadable: the page states nothing, so nothing lands
  assertEquals(lotPhase(applyBastaListing(lot, { ...open!, itemStatus: 'ITEM_CLOSED' }), now), null);
  assertEquals(lotPhase(applyBastaListing(lot, parseBastaItem({ data: { saleItem: null } })), now), null);
});
