// Run: deno test supabase/functions/extract-rmsothebys/
// The roster and sale days, from excerpts of RM's live pages read 2026-12-09 (fixtures/roster_2026-12-09.json).
import pages from './fixtures/roster_2026-12-09.json' with { type: 'json' };
import { mergeRoster, pickSweep, rosterCodes, saleDaysFromAuctionPage, sweepSliceOffset } from './auctionRoster.ts';

function equal(actual: unknown, expected: unknown, what = '') {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) {
    throw new Error(`${what} Expected ${JSON.stringify(expected)}, received ${JSON.stringify(actual)}`);
  }
}
const read = (f: string): string => (pages as Record<string, string>)[f];

Deno.test('the results page names every 2026 sale, including the sixteen the hand-typed rotation never read', () => {
  const codes = rosterCodes(read('results.html'));
  for (const c of ['HF26', 'ZU26', 'WM26', 'WP26', 'TC26', 'S0526', 'S0626', 'S0726', 'S0926', 'MW26', 'DL26', 'MU26', 'S1226', 'LF26', '0726']) {
    equal(codes.includes(c), true, `${c} in roster:`);
  }
  equal(codes.length, new Set(codes).size, 'each code once:');
});

Deno.test('the upcoming page names the 2027 sales; a code on both pages is one roster entry', () => {
  const roster = mergeRoster(read('results.html'), read('upcoming.html'));
  const az27 = roster.find((s) => s.code === 'AZ27');
  equal(az27?.pages, ['upcoming']);
  equal(roster.filter((s) => s.code === 'AD26').length, 1);
  equal(mergeRoster(null, null), []);
});

Deno.test("a sale's days come from its own page's schema.org Event", () => {
  equal(saleDaysFromAuctionPage(read('auction_hf26.html')), { name: 'The Hershey Auction 2026', date: '2026-10-07', lastDate: '2026-10-08', locality: 'Hershey' });
  equal(saleDaysFromAuctionPage(read('auction_s1226.html')), { name: 'Sealed December', date: '2026-12-02', lastDate: '2026-12-02', locality: null });
  equal(saleDaysFromAuctionPage('<html>no event</html>'), null);
  equal(saleDaysFromAuctionPage('<script type="application/ld+json">{"@type":"Event","startDate":"2026-13-40"}</script>'), null, 'an impossible day is no day:');
  equal(saleDaysFromAuctionPage('<script type="application/ld+json">{"@type":"Event","startDate":"2026-10-08","endDate":"2026-10-07"}</script>'), null, 'an end before the start is no day:');
});

Deno.test('a sweep reads every settling sale and one more in turn; a sale with no days is read only in turn', () => {
  const roster = ['AD26', 'AZ27', 'HF26', 'MU26', 'S1226', 'XX26'].map((code) => ({ code, pages: ['results' as const] }));
  const days = new Map([
    ['AD26', { date: '2026-12-09', lastDate: '2026-12-10' }], ['AZ27', { date: '2027-01-28', lastDate: '2027-01-29' }],
    ['HF26', { date: '2026-10-07', lastDate: '2026-10-08' }], ['MU26', { date: '2026-11-20', lastDate: '2026-11-20' }],
    ['S1226', { date: '2026-12-02', lastDate: '2026-12-02' }],
  ]);
  equal(pickSweep(roster, days, '2026-12-09', 2), { settling: ['AD26'], turn: 'HF26' });
  equal(pickSweep(roster, days, '2026-12-04', 0), { settling: ['S1226'], turn: 'AD26' });
  equal(pickSweep(roster, days, '2026-12-09', 0), { settling: ['AD26'], turn: null }, 'the turn is not read twice:');
  const seen = new Set(Array.from({ length: 6 }, (_, i) => pickSweep(roster, days, '2026-12-20', i).turn));
  equal(seen.size, 6, 'six turns read all six sales:');
});

Deno.test('a large sale is written a slice per sweep, every lot within one cycle of slices', () => {
  equal(sweepSliceOffset(60, 80, 7), 0);
  equal([0, 1, 2, 3].map((t) => sweepSliceOffset(168, 80, t)), [0, 80, 160, 0]);
  equal(sweepSliceOffset(192, 80, -1), 160);
});
