// @vitest-environment jsdom
import React, { act } from 'react';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { createRoot } from 'react-dom/client';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
const rpc = vi.hoisted(() => vi.fn());
vi.mock('../../lib/supabase', () => ({ supabase: { rpc } }));
import { hasLiveAuction } from './buildAuctionPulse';
import { noBidLine, pulseWithOpenLot, useOpenLot, type OpenLot } from './openLot';
import type { AuctionPulse } from './types';

const now = Date.parse('2026-12-31T14:00:00Z');
const at = (hours: number) => new Date(now + hours * 3_600_000).toISOString();
const lot = (over: Partial<OpenLot> = {}): OpenLot => ({ house: 'collecting-cars', label: 'Collecting Cars', listing_url: 'https://collectingcars.com/for-sale/a', ends_at: at(48),
  currency: 'GBP', current_bid: 4000, bid_count: 7, opening_price: null, no_reserve: false, read_at: at(-0.1), ...over });
const event = (over: Partial<AuctionPulse> = {}): AuctionPulse => ({ platform: 'collecting_cars', listing_url: 'https://www.collectingcars.com/for-sale/a/', listing_status: 'active',
  end_date: at(47), current_bid: 3500, bid_count: 5, watcher_count: 90, view_count: null, comment_count: 12, last_bid_at: null, last_comment_at: null, updated_at: null,
  currency_code: null, source_observed_at: at(-2), ...over });

describe('the car\'s auction state with its open lot in it', () => {
  it('leaves the state alone without a lot', () => {
    const state = event();
    expect(pulseWithOpenLot(state, null)).toBe(state);
    expect(pulseWithOpenLot(null, null)).toBeNull();
  });
  it('shows a lot no event row knows, at a house the page has no list entry for', () => {
    const shown = pulseWithOpenLot(null, lot({ house: 'ebay-motors', listing_url: 'https://ebay.com/itm/1', current_bid: null, bid_count: 0 }));
    expect(hasLiveAuction(shown)).toBe(true);
    expect(shown).toMatchObject({ end_date: at(48), currency_code: 'GBP', current_bid: null, bid_count: 0, watcher_count: null });
  });
  it('takes bid, close, currency and clock from the lot and keeps the watchers and comments of the same run', () => {
    expect(pulseWithOpenLot(event(), lot())).toMatchObject({ platform: 'collecting_cars', current_bid: 4000, bid_count: 7, end_date: at(48), currency_code: 'GBP',
      source_observed_at: at(-0.1), watcher_count: 90, comment_count: 12 });
  });
  it('keeps the bid the event row read later, never one without a clock', () => {
    expect(pulseWithOpenLot(event({ source_observed_at: at(0) }), lot())).toMatchObject({ current_bid: 3500, bid_count: 5, source_observed_at: at(0), end_date: at(48) });
    expect(pulseWithOpenLot(event(), lot({ read_at: null }))?.current_bid).toBe(3500);
    expect(pulseWithOpenLot(event({ source_observed_at: null }), lot({ read_at: null }))?.current_bid).toBe(4000);
  });
  it('does not bring back a bid the board withholds', () => {
    expect(pulseWithOpenLot(event({ source_observed_at: at(-30) }), lot({ current_bid: null, bid_count: null, read_at: at(-30) }))).toMatchObject({ current_bid: null, bid_count: null });
  });
  it('takes nothing from an earlier run under the same link or from another listing', () => {
    for (const other of [event({ listing_status: 'unsold', end_date: at(-400), final_price: 9000 } as any), event({ listing_url: 'https://collectingcars.com/for-sale/b' })]) {
      const shown = pulseWithOpenLot(other, lot());
      expect(shown).toMatchObject({ listing_status: 'active', current_bid: 4000, watcher_count: null, comment_count: null });
      expect(shown).not.toHaveProperty('final_price');
    }
  });
  it('lets an end that came after the lot was last read stand', () => {
    const ended = event({ listing_status: 'sold', end_date: at(-0.05) });
    expect(pulseWithOpenLot(ended, lot())).toBe(ended);
  });
});

it('says of a lot without a bid what the phone says', () => {
  const line = (over: Partial<OpenLot>) => noBidLine(pulseWithOpenLot(null, lot({ currency: 'USD', current_bid: null, bid_count: null, read_at: null, ...over })), now);
  expect(line({ bid_count: 0, opening_price: 5000 })).toBe('No bids yet · opens at $5,000');
  expect(line({ bid_count: 0, opening_price: 5000, currency: 'EUR', no_reserve: true, read_at: at(-2) })).toBe('No bids yet · opens at €5,000 · no reserve');
  expect(line({ read_at: at(-53) })).toBe('Bid checked 2d ago');
  expect(line({ read_at: at(-14), no_reserve: true, opening_price: 5000 })).toBe('Bid checked 14h ago · no reserve');
  expect(line({ read_at: at(-0.5) })).toBe('Bid checked 30m ago');
  expect(line({})).toBe('No bids yet');
  expect(line({ current_bid: 300 })).toBeNull();
  expect(noBidLine(event({ current_bid: null }), now)).toBeNull();
});

describe('reading the lot', () => {
  let shown: OpenLot | null; const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  const host = document.createElement('div'); let root: ReturnType<typeof createRoot>;
  const Page = ({ status }: { status: string }) => { shown = useOpenLot({ id: 'v', sale_status: status }); return null; };
  const wait = (minutes: number) => act(async () => { await vi.advanceTimersByTimeAsync(minutes * 60_000 + 50); });
  const open = async (status = 'auction_live') => { await act(async () => root.render(<QueryClientProvider client={client}><Page status={status} /></QueryClientProvider>)); await wait(0); };
  beforeEach(() => { (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true; vi.useFakeTimers(); vi.setSystemTime(now); rpc.mockReset(); root = createRoot(host); });
  afterEach(async () => { await act(async () => root.unmount()); client.clear(); vi.useRealTimers(); });

  it('asks only for a car its row calls at auction', async () => {
    await open('for_sale');
    expect(rpc).not.toHaveBeenCalled(); expect(shown).toBeNull();
  });
  it('reads it again every minute, and lets a lot the house took off go', async () => {
    rpc.mockResolvedValueOnce({ data: lot(), error: null }).mockResolvedValueOnce({ data: lot({ current_bid: 4200 }), error: null }).mockResolvedValue({ data: null, error: null });
    await open(); expect(rpc).toHaveBeenCalledWith('vehicle_open_lot', { p_vehicle_id: 'v' }); expect(shown?.current_bid).toBe(4000);
    await wait(1); expect(shown?.current_bid).toBe(4200);
    await wait(1); expect(shown).toBeNull();
    await wait(5); expect(rpc).toHaveBeenCalledTimes(3);
  });
  it('keeps a lot past its close for its result, and stops asking ten minutes later', async () => {
    const closing = lot({ ends_at: new Date(now + 90_000).toISOString() });
    rpc.mockResolvedValueOnce({ data: closing, error: null }).mockResolvedValueOnce({ data: closing, error: null }).mockResolvedValue({ data: null, error: null });
    await open(); await wait(3); expect(shown?.ends_at).toBe(closing.ends_at);
    await wait(12); const asked = rpc.mock.calls.length; await wait(10);
    expect(rpc.mock.calls.length).toBe(asked); expect(shown?.ends_at).toBe(closing.ends_at);
  });
  it('shows nothing of its own while the read fails', async () => {
    rpc.mockResolvedValue({ data: null, error: { code: 'PGRST202', message: 'not found' } });
    await open(); await wait(1); expect(shown).toBeNull();
  });
});
