import { describe, expect, it } from 'vitest';
import { carName, monthYear, outcomeOf, resultLine, safeUrl, spendPrefix, summarize, usd, type WorthItCar } from './worthIt';

const car = (over: Partial<WorthItCar>): WorthItCar => ({
  slug: 's', year: 1993, make: 'Ferrari', model: '512 TR', bought_usd: 100, bought_on: '2022-03-17', spend_usd: 10,
  spend_kind: 'at_least', witness_class: 'seller_statement', quote: null, sold_usd: 120, sold_on: '2026-10-19',
  result_usd: 10, buy_listing_url: null, sell_listing_url: null, statement_read_at: null, ...over,
});

describe('worth-it helpers', () => {
  it('splits results at the $1,000 band', () => {
    expect(outcomeOf(51500)).toBe('made');
    expect(outcomeOf(150)).toBe('even');
    expect(outcomeOf(-999)).toBe('even');
    expect(outcomeOf(-1000)).toBe('lost');
    expect(resultLine(-54000)).toBe('Lost $54,000');
    expect(resultLine(150)).toBe('Broke even');
  });

  it('labels spend by what the seller stated', () => {
    expect(spendPrefix('at_least')).toBe('over ');
    expect(spendPrefix('estimate')).toBe('about ');
    expect(spendPrefix('total')).toBe('');
  });

  it('formats money, months and names', () => {
    expect(usd(-18944)).toBe('$18,944');
    expect(monthYear('2022-03-17')).toBe('Mar 2022');
    expect(monthYear(null)).toBe('');
    expect(carName({ year: 1993, make: 'Ferrari', model: '512 TR' })).toBe('1993 Ferrari 512 TR');
  });

  it('totals come from the rows', () => {
    const s = summarize([
      car({ bought_usd: 190000, spend_usd: 61000, sold_usd: 302500, result_usd: 51500 }),
      car({ bought_usd: 18750, spend_usd: 8600, sold_usd: 27500, result_usd: 150 }),
      car({ bought_usd: 56000, spend_usd: 37000, sold_usd: 39000, result_usd: -54000 }),
    ]);
    expect(s).toEqual({ cars: 3, made: 1, even: 1, lost: 1, spend: 106600, gain: 104250, net: -2350 });
  });

  it('draws only http links', () => {
    expect(safeUrl('https://bringatrailer.com/listing/x')).toBe('https://bringatrailer.com/listing/x');
    expect(safeUrl('javascript:alert(1)')).toBeNull();
    expect(safeUrl(null)).toBeNull();
  });
});
