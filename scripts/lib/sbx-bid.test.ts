// Bid-box text as it stands on archived SBX listing pages (listing_page_snapshots, platform sbx-cars; lot and capture day beside each).
import { strictEqual as eq, deepStrictEqual as same } from 'node:assert';
import { readSbxBox } from './sbx-bid.ts';

const CASES: [string, string, string | null, [string, number, string] | null][] = [
  ['lot 609, 2026-02-10: the end day is no bid', 'Unsold - Ended 10 February 4 AM Phnom Penh, Cambodia Car location', 'unsold', null],
  ['lot 21, 2026-02-13: sold without a stated price', 'Sold - Ended 3 June 10:59 AM Weitersberg, Germany Car location Sold This lot was sold privately after the auction finished on 3 June', 'sold', null],
  ['lot 19, 2026-01-17: a price after an end day', 'Sold - Ended 9 May 5:06 PM Dubai, UAE Car location Sold This auction was sold privately for US$6,000,000 Ended 9 May at 5:06 PM', 'sold', ['sold', 6000000, 'USD']],
  ['lot 491, 2026-01-17: watchers are no bid', 'Available Now For a limited time, this vehicle is available for sale 40 Watching Inquire', null, null],
  ['lot 570, 2026-01-18: dirhams stay dirhams', '682,000 AED Current bid by: NBH_72BMW 9 days Time Left 6 Bids 20 Watching', 'live', ['bid', 682000, 'AED']],
  ['lot 475: sold in dirhams', 'Sold For 1,210,000 AED Ended 9 October 6 PM Dubai, UAE', 'sold', ['sold', 1210000, 'AED']],
  ['lot 594, 2026-01-18: euros', '€30,000 Current bid by: Alex_Rides 9 days Time Left', 'live', ['bid', 30000, 'EUR']],
  ['lot 575, 2026-01-18: dollars, no spaces as textContent gives them', 'US$72,000Current bid by:RWilsonAuto8 daysTime Left19 Bids', 'live', ['bid', 72000, 'USD']],
  ['lot 676, 2026-03-17: the later page', 'Highest bid: AED 435,000 by MunaJ09 AED Place a Bid', 'live', ['bid', 435000, 'AED']],
  ['no box on the page', '', null, null],
  ['a labelled number without a currency', 'Current bid: 43 Watching', null, null],
];

for (const [name, text, state, money] of CASES) {
  Deno.test(name, () => {
    const got = readSbxBox(text);
    eq(got.state, state);
    same(got.money, money && { kind: money[0], amount: money[1], currency: money[2] });
  });
}
