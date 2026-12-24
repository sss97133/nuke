// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { Listing } from './criteria';
import { SaleEvidence } from './SaleEvidence';

const rpc = vi.hoisted(() => vi.fn());
vi.mock('../../../lib/supabase', () => ({ supabase: { rpc } }));
vi.mock('../../PrefetchLink', async () => ({ default: (await import('react-router-dom')).Link }));

const listing = { vehicle_id:'subject', year:1960, make:'Chevrolet', model:'Impala' } as Listing;
const sourceUrl = 'https://bringatrailer.com/listing/1960-example-1/';
const sale = {
  sourceUrl, unitSource:sourceUrl, amount:22500, vehicleId:'other', currency:'USD',
  knownAt:'2026-03-04T11:01:07Z', eventAt:'2018-03-08', outcome:'sold',
  priceBasis:'published_bid_excluding_fees', conditionEvidence:'unknown',
};
const recent = {
  cohort:{ key:'Chevrolet:Impala:1960', label:'1960 Chevrolet Impala', basis:'exact_recorded_year_model_context', complete:true },
  coverage:{ member_rows:450, complete:true }, subject:{ vehicle_id:'subject' },
  currency:'USD', knowledge_mode:'retrospective', minimum_sales:10, eligible:[],
  event_from:'2023-12-23T00:15:33.123456+00:00', event_before:'2026-12-23T00:15:33.123456+00:00',
  evidence_as_of:'2026-12-23T00:15:33.123456+00:00', computed_at:'2026-12-23T00:15:33.123456+00:00',
};
const past = { ...recent, event_from:'2016-12-23T00:00:00+00:00', eligible:[sale,{...sale,vehicleId:'subject',
  sourceUrl:sourceUrl.replace('-1/', '-2/'),unitSource:sourceUrl.replace('-1/', '-2/'),amount:9900}] };

Object.assign(globalThis, { IS_REACT_ACT_ENVIRONMENT: true });
let root: ReturnType<typeof createRoot>, client: QueryClient;
beforeEach(() => {
  rpc.mockReset();
  root = createRoot(document.body.appendChild(document.createElement('div')));
  client = new QueryClient();
});
afterEach(async () => {
  await act(async () => root.unmount());
  client.clear();
  document.body.replaceChildren();
});
function reply(receipt: unknown) {
  rpc.mockReturnValueOnce({abortSignal:async () => ({ data:{receipt}, error:null })});
}
async function waitForText(text:string) {
  for (let n=0; n<25 && !document.body.textContent?.includes(text); n++) {
    await act(async () => { await new Promise(resolve => setTimeout(resolve,10)); });
  }
  expect(document.body.textContent).toContain(text);
}
async function open() {
  await act(async () => root.render(<MemoryRouter><QueryClientProvider client={client}>
    <SaleEvidence row={listing} />
  </QueryClientProvider></MemoryRouter>));
  expect(rpc).not.toHaveBeenCalled();
  await act(async () => { document.querySelector('summary')!.click(); });
  await waitForText('No qualifying sales');
  expect(rpc).toHaveBeenCalledTimes(1);
}
async function choose(text:string) {
  const b = Array.from(document.querySelectorAll('button')).find(b => b.textContent === text);
  expect(b).toBeDefined();
  await act(async () => b!.click());
}

describe('classified sale dates', () => {
  it('only extends the window on request, pins the cutoffs, and preserves both the source and subject exclusion', async () => {
    reply(recent); reply(past);
    await open();
    expect(document.querySelector('[role="status"]')?.textContent).toContain(
      'No qualifying sales from Bring a Trailer. Nuke has 450 records for this year, make and model across sources.',
    );
    await choose('10 years');
    await waitForText('$22,500');
    expect(rpc.mock.calls[1]).toEqual(['valuation_by_ymm', {
      p_year:1960,p_make:'Chevrolet',p_model:'Impala',p_currency:'USD',p_price:null,p_subject_vehicle_id:'subject',
      p_knowledge_mode:'retrospective',p_event_from:'2016-12-23T00:00:00Z',
      p_event_before:recent.event_before,p_evidence_as_of:recent.evidence_as_of,
    }]);
    expect(document.body.textContent).not.toContain('$9,900');
    expect(document.body.textContent).toContain('Bring a Trailer winning bids before fees.');
    expect(document.querySelector('time')?.textContent).toBe('Mar 8, 2018');
    expect(document.querySelector('.cb-sale a[target="_blank"]')?.getAttribute('href')).toBe(sourceUrl);
    const url = new URL(document.querySelector<HTMLAnchorElement>('.cb-market')!.href);
    expect(url.searchParams.get('sales_from')).toBe('2016-12-23');
    expect(url.searchParams.get('vehicle_id')).toBe('subject');
    await choose('3 years');
    await waitForText('No qualifying sales');
    expect(document.body.textContent).not.toContain('$22,500');
    expect(document.querySelector('.cb-market')?.getAttribute('href')).not.toContain('sales_from');
    expect(rpc).toHaveBeenCalledTimes(2);
  });
  it.each([
    {cohort:{...recent.cohort,key:'another model'}},
    {event_before:'2026-12-23T00:15:33.123457+00:00'},
    {event_from:recent.event_from},
    {event_from:'2016-12-23T00:00:00.000001+00:00'},
    {evidence_as_of:'2026-12-22T00:00:00+00:00'},
    {coverage:{...recent.coverage, complete:false}},
    {subject:{vehicle_id:'another car'}},
  ])('keeps the recent result available when the longer response changes %o', async patch => {
    reply(recent); reply({...past,...patch});
    await open();
    await choose('10 years');
    await waitForText('Couldn’t load sale evidence');
    expect(document.body.textContent).not.toContain('$22,500');
    await choose('3 years');
    await waitForText('No qualifying sales');
  });
});
