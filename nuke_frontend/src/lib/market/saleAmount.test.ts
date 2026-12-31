import { describe, expect, it } from 'vitest';
import { rowSaysSold, saleAmount, withoutAskAsSale } from './saleAmount';
import { outcome } from '../../components/map/oneMapService';
import { resolveVehiclePrice } from '../../feed/utils/feedPriceResolution';
import { computePrimaryPrice } from '../../services/priceSignalService';

const bat = { sale_price: 42000, sale_status: 'sold', auction_outcome: 'sold' };
const mecum = { sale_price: '88,000', sale_status: 'available', auction_outcome: 'sold' };
const facebookAsk = { sale_price: 39500, asking_price: 39500, sale_status: 'available' };
const oldRow = { sale_price: 61000 };

describe('saleAmount', () => {
  it('is a sale only when the row says sold', () => {
    expect(saleAmount(bat)).toEqual({ kind: 'sold', amount: 42000 });
    expect(saleAmount(mecum)).toEqual({ kind: 'sold', amount: 88000 });
    expect(saleAmount({ ...oldRow, sale_status: 'available', sale_confirmed: true })?.kind).toBe('sold');
    expect(saleAmount({ sale_price: 500, vehicle_events: [{ event_status: 'sold', final_price: 500 }] })?.kind).toBe('sold');
  });
  it('is an ask when it equals the ask, and nothing named when nothing explains it', () => {
    expect(saleAmount(facebookAsk)).toEqual({ kind: 'asking', amount: 39500 });
    expect(saleAmount(oldRow)).toEqual({ kind: null, amount: 61000 });
    expect(saleAmount({ ...oldRow, asking_price: 55000 })?.kind).toBeNull();
    expect(saleAmount({ sale_price: null })).toBeNull();
    expect(rowSaysSold(null)).toBe(false);
  });
  it('takes only an ask out of sale_price', () => {
    expect(withoutAskAsSale(facebookAsk).sale_price).toBeNull();
    expect(withoutAskAsSale(bat)).toBe(bat);
    expect(withoutAskAsSale(oldRow)).toBe(oldRow);
  });
});

describe('the other places that print a sale', () => {
  const none = { sold_price: null, asking_price: null, auction_outcome: null, sale_status: null };
  it('the map', () => {
    expect(outcome({ ...none, ...facebookAsk } as any)).toEqual({ word: 'asking', price: 39500 });
    expect(outcome({ ...none, ...bat } as any)).toEqual({ word: 'sold', price: 42000 });
    expect(outcome({ ...none, ...oldRow } as any)).toEqual({ word: '', price: null });
  });
  it('the feed card', () => {
    expect(resolveVehiclePrice(facebookAsk)).toMatchObject({ source: 'asking', amount: 39500, isSold: false });
    expect(resolveVehiclePrice(bat)).toMatchObject({ source: 'sale', isSold: true, badgeText: 'SOLD $42,000' });
    expect(resolveVehiclePrice(oldRow)).toMatchObject({ source: 'none', amount: 61000, isSold: false, badgeText: '$61,000' });
  });
  it('the content card', () => {
    expect(computePrimaryPrice(facebookAsk).label).toBe('ASK');
    expect(computePrimaryPrice(mecum as any).label).toBe('SOLD');
    expect(computePrimaryPrice(oldRow).label).toBeNull();
  });
});
