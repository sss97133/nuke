import { expect, it, vi } from 'vitest';
vi.mock('../lib/supabase', () => ({ supabase: {} }));
import { readEveryPage } from './AuctionMarketplace';

const table = (n: number, failAt?: number) => {
  const asked: number[] = [];
  const read = async (from: number, to: number) => {
    asked.push(from);
    return { data: from === failAt ? null : Array.from({ length: Math.max(0, Math.min(n, to + 1) - from) }, (_, i) => from + i) };
  };
  return { asked, read };
};
const upTo = (n: number) => Array.from({ length: n }, (_, i) => i);

it('reads every row in order past the old 3,000 limit', async () => {
  const t = table(5229);
  expect(await readEveryPage(t.read)).toEqual(upTo(5229));
  expect(t.asked).toEqual([0, 1000, 2000, 3000, 4000, 5000, 6000]);
});
it('asks once when one page holds everything', async () => {
  const t = table(940);
  expect(await readEveryPage(t.read)).toHaveLength(940);
  expect(t.asked).toEqual([0]);
});
it('a failed page ends the list without a gap, and the page count is bounded', async () => {
  expect(await readEveryPage(table(5229, 2000).read)).toEqual(upTo(2000));
  expect(await readEveryPage(table(50_000).read)).toHaveLength(10_000);
});
