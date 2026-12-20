// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { MemoryRouter, useNavigate } from 'react-router-dom';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { readFileSync } from 'node:fs';
const fixture = vi.hoisted(() => ({ rpc: vi.fn(), from: vi.fn() }));
vi.mock('../lib/supabase', () => ({ supabase: { rpc: fixture.rpc, from: fixture.from } }));
import Valuation from './Valuation';

function evidence(n = 10, currency = 'USD') {
  const eligible = Array.from({ length: n }, (_, i) => ({ vehicleId: `synthetic-${i}`, sourceUrl: `https://bringatrailer.com/listing/synthetic-${i}/`,
    amount: (i + 1) * 1000, outcome: 'sold', eventAt: '2025-06-15', knownAt: '2025-06-16T00:00:00Z',
    currency, priceBasis: 'published_bid_excluding_fees', unitSource: `https://bringatrailer.com/listing/synthetic-${i}/`, conditionEvidence: 'unknown' }));
  return { query: { year: 1970, make: 'Synthetic', model: 'Coupe' }, stats: { sold_count: n, median: n>=10 ? (n+1)*500 : null,
    p10: n>=10 ? 1000+(n-1)*100 : null, p90: n>=10 ? 1000+(n-1)*900 : null, min: n>=10 ? 1000 : null, max: n>=10 ? n*1000 : null,
      avg: n>=10 ? (n+1)*500 : null, last_sale: '2025-06-15', first_sale: '2025-06-15', avg_bid_count: null, avg_comment_count: null }, comparables: [],
    receipt: { method: 'source_sale_price_midrank_v1', cohort: { key: 'synthetic', label: '1970 Synthetic Coupe', basis: 'registered_same_year_model_context', complete: true }, eligible,
      event_from: '2024-01-01T00:00:00Z', event_before: '2026-01-01T00:00:00Z', evidence_as_of: '2026-01-02T00:00:00Z', computed_at: '2026-01-03T00:00:00Z',
      knowledge_mode: 'retrospective', currency, minimum_sales: 10, coverage: { member_rows: 20, qualified_sales: n, condition_scalar_recorded: 0,
        body_recorded: 4, engine_recorded: 3, transmission_recorded: 2, conflicting_source_lots: 1,
        inline_raw_verified: n, archived_admitted: 0 }, exclusions: { currency_unknown: 2 } } };
}
let container: HTMLDivElement, root: Root;
let navigate: (path: string) => void, exports: Blob[];
const OriginalURL = URL;
function RoutedValuation() { navigate = useNavigate(); return <Valuation />; }
async function render(query = 'year=1970&make=Synthetic&model=Coupe&price=5000&as_of=2026-01-01&currency=USD') {
  await act(async () => root.render(<MemoryRouter initialEntries={[`/valuation?${query}`]}><RoutedValuation /></MemoryRouter>));
}
async function submit() { await act(async () => { container.querySelector('form')!.dispatchEvent(new Event('submit',{ bubbles: true,cancelable: true })); }); }
const saveButton = () => [...container.querySelectorAll('button')].find(b => b.textContent==='Save this evidence receipt')!;
async function exportedReceipt() {
  await act(async () => saveButton().click());
  const blob=exports[exports.length-1];
  return new Promise<any>((resolve,reject) => {
    const reader=new FileReader(); reader.onload=() => resolve(JSON.parse(reader.result as string)); reader.onerror=reject; reader.readAsText(blob);
  });
}
function deferred() {
  let resolve!: (value: { data: ReturnType<typeof evidence>; error: null }) => void, reject!: (error: Error) => void;
  const promise=new Promise<{ data: ReturnType<typeof evidence>; error: null }>((yes,no) => { resolve=yes; reject=no; });
  return { promise,resolve,reject };
}
async function enter(label: string,value: string) {
  const input = [...container.querySelectorAll('label')].find(l => l.textContent?.includes(label))!.querySelector('input')!;
  await act(async () => {
    Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value')!.set!.call(input,value);
    input.dispatchEvent(new Event('input',{ bubbles: true }));
  });
}
beforeEach(() => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
  fixture.from.mockReset();
  const labels = { select: vi.fn().mockReturnThis(), in: vi.fn().mockReturnThis(), eq: vi.fn().mockReturnThis(), is: vi.fn().mockReturnThis(), or: vi.fn().mockResolvedValue({ data: [], error: null }) };
  fixture.from.mockReturnValue(labels);
  fixture.rpc.mockReset(); fixture.rpc.mockResolvedValue({ data: evidence(), error: null });
  exports=[];
  vi.stubGlobal('URL',class extends OriginalURL {
    static createObjectURL(blob: Blob | MediaSource) { exports.push(blob as Blob); return 'blob:synthetic-receipt'; }
    static revokeObjectURL() {}
  });
  vi.spyOn(HTMLAnchorElement.prototype,'click').mockImplementation(() => {});
  container=document.createElement('div'); document.body.appendChild(container); root=createRoot(container);
});
afterEach(async () => { await act(async () => root.unmount()); container.remove(); vi.restoreAllMocks(); vi.unstubAllGlobals(); });

describe('comparison evidence revisions in the actual page', () => {
  it('retains both receipts, exposes changed inputs and recalculates the same amount reference', async () => {
    const prior = evidence(), next = evidence();
    next.receipt.eligible[0].amount = 12000;
    fixture.rpc.mockResolvedValueOnce({ data: prior, error: null }).mockResolvedValueOnce({ data: next, error: null });
    await render(); await submit();
    const panel = container.querySelector('[aria-label="Evidence changes since previous lookup"]');
    expect(panel?.textContent).toContain('0 entered · 0 left · 1 revised');
    expect(panel?.textContent).toContain('percentile: 45.0 → 35.0');
    expect(panel?.textContent).toContain('Changed fields: amount');
    const saved = await exportedReceipt();
    expect(saved.sourceReceipt).toEqual(next.receipt);
    expect(saved.evidenceRevision.previousSourceReceipt).toEqual(prior.receipt);
    expect(saved.evidenceRevision.before.comparison.percentile).toBe(45);
    expect(saved.evidenceRevision.after.comparison.percentile).toBe(35);
    await enter('Amount reference', '8000');
    expect(panel?.textContent).toContain('percentile: 75.0 → 65.0');
    expect(fixture.rpc).toHaveBeenCalledTimes(2);
  });
  it('asks once more after a timeout, and only after a timeout', async () => {
    const timeout = { data: null, error: { code: '57014', message: 'canceling statement due to statement timeout' } };
    fixture.rpc.mockResolvedValueOnce(timeout);
    await render();
    expect(fixture.rpc).toHaveBeenCalledTimes(2);
    expect(fixture.rpc.mock.calls[1]).toEqual(fixture.rpc.mock.calls[0]);
    expect(container.textContent).not.toContain('took too long to load');
    fixture.rpc.mockClear(); fixture.rpc.mockResolvedValueOnce(timeout).mockResolvedValueOnce(timeout);
    await submit();
    expect(fixture.rpc).toHaveBeenCalledTimes(2);
    expect(container.textContent).toContain('took too long to load');
    fixture.rpc.mockClear(); fixture.rpc.mockResolvedValueOnce({ data: null, error: { code: '42501', message: 'permission denied' } });
    await submit();
    expect(fixture.rpc).toHaveBeenCalledTimes(1);
  });
  it('preserves the last successful pair after a failed refresh and clears it for another requested cohort', async () => {
    fixture.rpc.mockResolvedValueOnce({ data: evidence(11), error: null }).mockResolvedValueOnce({ data: evidence(), error: null });
    await render(); await submit();
    const previous = (await exportedReceipt()).evidenceRevision;
    fixture.rpc.mockResolvedValueOnce({ data: null, error: { message: 'refresh failed' } });
    await submit();
    expect((await exportedReceipt()).evidenceRevision).toEqual(previous);
    await enter('Model', 'Roadster');
    expect(container.querySelector('[aria-label="Evidence changes since previous lookup"]')).toBeNull();
    const next = evidence(); next.query.model = 'Roadster';
    fixture.rpc.mockResolvedValueOnce({ data: next, error: null });
    await submit();
    expect((await exportedReceipt()).evidenceRevision).toBeNull();
  });
  it('withholds revision counts when the resolved rolling window changes', async () => {
    const next = evidence(); next.receipt.event_from = '2024-01-02T00:00:00Z';
    fixture.rpc.mockResolvedValueOnce({ data: evidence(), error: null }).mockResolvedValueOnce({ data: next, error: null });
    await render(); await submit();
    const panel = container.querySelector('[aria-label="Evidence changes since previous lookup"]');
    expect(panel?.textContent).toContain('comparison scope changed');
    expect(panel?.textContent).not.toContain('0 entered');
    expect((await exportedReceipt()).evidenceRevision.counts).toBeNull();
  });
  it('pins a default sales window for an explicit evidence refresh', async () => {
    await render('year=1970&make=Synthetic&model=Coupe&price=5000');
    expect(fixture.rpc.mock.calls[0][1]).toMatchObject({ p_event_from: null, p_event_before: null });
    await submit();
    expect(fixture.rpc.mock.calls[1][1]).toMatchObject({ p_event_from: '2024-01-01T00:00:00Z', p_event_before: '2026-01-01T00:00:00Z', p_evidence_as_of: null });
    expect((await exportedReceipt()).evidenceRevision.counts).toMatchObject({ before: 10, after: 10, unchanged: 10 });
  });
});

// CI feeds this suite output from the actual tracked PostgreSQL reader and
// supersession writer. Ordinary unit runs do not pretend to exercise Postgres.
describe.skipIf(!process.env.NUKE_SALE_CORRECTION_RECEIPTS)('PostgreSQL correction reaches the public comparison page', () => {
  const receipts = () => JSON.parse(readFileSync(process.env.NUKE_SALE_CORRECTION_RECEIPTS!, 'utf8'));
  it('shows the sanctioned correction, keeps the earlier inputs and leaves the control evaluation unchanged', async () => {
    const actual = receipts();
    fixture.rpc.mockResolvedValueOnce({ data: actual.before, error: null }).mockResolvedValueOnce({ data: actual.after, error: null });
    await render(); await submit();
    const panel = container.querySelector('[aria-label="Evidence changes since previous lookup"]');
    expect(panel?.textContent).toContain('0 entered · 0 left · 1 revised');
    expect(panel?.textContent).toContain('percentile: 40.9 → 50.0');
    const saved = await exportedReceipt();
    expect(saved.evidenceRevision.previousSourceReceipt).toEqual(actual.before.receipt);
    expect(saved.sourceReceipt).toEqual(actual.after.receipt);
    const change = saved.evidenceRevision.changes[0];
    expect(change.before.amount).toBe(11000); expect(change.after.amount).toBe(2000);
    expect(change.before.derivedObservationId).not.toBe(change.after.derivedObservationId);
    expect(actual.earlierReplay.receipt.eligible).toEqual(actual.earlierBefore.receipt.eligible);
    expect(actual.unaffectedAfter.receipt.eligible).toEqual(actual.unaffectedBefore.receipt.eligible);
    // Replay from the retained earlier response, without querying today's DB.
    const { comparePriceToSourceSales } = await import('../lib/dealRead/batComps');
    expect(comparePriceToSourceSales(saved.evidenceRevision.previousSourceReceipt.eligible, {
      cohort: saved.evidenceRevision.before.comparison.cohort, subject: saved.evidenceRevision.before.comparison.subject,
      eventFrom: saved.evidenceRevision.before.comparison.eventFrom, eventBefore: saved.evidenceRevision.before.comparison.eventBefore,
      evidenceAsOf: saved.evidenceRevision.before.comparison.evidenceAsOf, computedAt: saved.evidenceRevision.before.comparison.computedAt,
      knowledgeMode: saved.evidenceRevision.before.comparison.knowledgeMode, minimumSales: actual.before.receipt.minimum_sales,
    })).toEqual(saved.evidenceRevision.before.comparison);
  });
  it('withdraws the affected episode after the public parent becomes private', async () => {
    const actual = receipts();
    fixture.rpc.mockResolvedValueOnce({ data: actual.after, error: null }).mockResolvedValueOnce({ data: actual.withdrawn, error: null });
    await render(); await submit();
    const saved = await exportedReceipt();
    expect(saved.evidenceRevision.counts).toMatchObject({ before: 11, after: 10, left: 1, revised: 0 });
    expect(saved.evidenceRevision.changes[0].after).toBeNull();
    expect(saved.sourceReceipt.eligible).toHaveLength(10);
    expect(container.querySelector('.source-sales-records')?.textContent).not.toContain('synthetic-11/');
  });
});

describe('qualified cohort sale-price reader UI', () => {
  it('reads bounded public current labels without using them as sale-time features or changing the receipt', async () => {
    const data = evidence();
    const vehicle = '00000000-0000-4000-8000-000000000001';
    data.receipt.eligible[0].vehicleId = vehicle;
    const query = fixture.from.getMockImplementation()!();
    query.or.mockResolvedValue({ data: [{ id: vehicle, title: null, bat_listing_title: 'Engine-swapped coupe', listing_url: data.receipt.eligible[0].sourceUrl, discovery_url: null }], error: null });
    fixture.rpc.mockResolvedValue({ data, error: null });
    await render();
    expect(container.querySelector('.source-sales-records')?.textContent).toContain('Engine-swapped coupe');
    expect(container.querySelector('svg')).toBeNull();
    expect(container.querySelector<HTMLDetailsElement>('.source-sales-raw-position')?.open).toBe(false);
    expect(container.textContent).toContain('Sale-time features and condition are not matched');
    expect(query.in).toHaveBeenCalledWith('id', [vehicle]);
    expect(query.eq).toHaveBeenCalledWith('is_public', true);
    expect(query.is).toHaveBeenCalledWith('deleted_at', null);
    expect(query.or).toHaveBeenCalledWith('listing_kind.is.null,listing_kind.neq.non_vehicle_item');
    const receipt = await exportedReceipt();
    expect(receipt.sourceReceipt).toEqual(data.receipt);
    expect(receipt.comparison.eligible[0].conditionEvidence).toBe('unknown');
    await enter('Amount reference', '8000');
    expect(fixture.from).toHaveBeenCalledTimes(1);
    expect(fixture.rpc).toHaveBeenCalledTimes(1);
  });
  it.each(['different episode', 'duplicate rows', 'read error'])('withholds a %s label while retaining the attributed sold amounts', async reason => {
    const data = evidence(), vehicle = '00000000-0000-4000-8000-000000000001';
    data.receipt.eligible[0].vehicleId = vehicle;
    const row = { id: vehicle, title: 'Borrowed restomod title', bat_listing_title: null, listing_url: data.receipt.eligible[0].sourceUrl, discovery_url: null };
    const query = fixture.from.getMockImplementation()!();
    query.or.mockResolvedValue({ data: reason === 'different episode' ? [{ ...row, listing_url: 'https://bringatrailer.com/listing/another-episode/' }] : [row, row], error: reason === 'read error' ? { message: 'label read failed' } : null });
    fixture.rpc.mockResolvedValue({ data, error: null }); await render();
    expect(container.querySelector('.source-sales-records')?.textContent).not.toContain('Borrowed restomod title');
    expect(container.querySelectorAll('.source-sales-records>li')).toHaveLength(10);
    expect(container.querySelector('.source-sales-records>li:last-child')?.textContent).toContain('Recorded title unavailable');
    expect((await exportedReceipt()).sourceReceipt).toEqual(data.receipt);
    if (reason === 'read error') expect(container.querySelector('[role=status]')?.textContent).toContain('Current vehicle labels could not be read');
  });
  it('ignores a late metadata response after a refreshed receipt changes the source episode', async () => {
    const first = evidence(), next = evidence(), vehicle = '00000000-0000-4000-8000-000000000001';
    first.receipt.eligible[0].vehicleId = vehicle; next.receipt.eligible[0].vehicleId = vehicle;
    next.receipt.eligible[0].sourceUrl = 'https://bringatrailer.com/listing/later-source/';
    next.receipt.eligible[0].unitSource = next.receipt.eligible[0].sourceUrl;
    let resolve!: (value: { data: unknown[]; error: null }) => void;
    const pending = new Promise<{ data: unknown[]; error: null }>(yes => { resolve = yes; });
    const query = fixture.from.getMockImplementation()!();
    query.or.mockReturnValueOnce(pending).mockResolvedValue({ data: [{ id: vehicle, title: 'New episode label', listing_url: next.receipt.eligible[0].sourceUrl }], error: null });
    fixture.rpc.mockResolvedValueOnce({ data: first, error: null }).mockResolvedValueOnce({ data: next, error: null });
    await render(); await submit();
    expect(container.querySelector('.source-sales-records')?.textContent).toContain('New episode label');
    await act(async () => resolve({ data: [{ id: vehicle, title: 'Old episode label', listing_url: first.receipt.eligible[0].sourceUrl }], error: null }));
    expect(container.querySelector('.source-sales-records')?.textContent).toContain('New episode label');
    expect(container.querySelector('.source-sales-records')?.textContent).not.toContain('Old episode label');
    expect((await exportedReceipt()).sourceReceipt).toEqual(next.receipt);
  });
  it('shares one initial reader promise during StrictMode replay and refreshes explicitly afterward', async () => {
    const pending = deferred(); fixture.rpc.mockReturnValueOnce(pending.promise);
    await act(async () => root.render(<React.StrictMode><MemoryRouter initialEntries={['/valuation?year=1970&make=Synthetic&model=Coupe&currency=USD']}><RoutedValuation /></MemoryRouter></React.StrictMode>));
    expect(fixture.rpc).toHaveBeenCalledTimes(1);
    await act(async () => pending.resolve({ data: evidence(), error: null }));
    expect(container.querySelector('.source-sales')).not.toBeNull();
    expect(container.textContent).toContain('Median recorded sale');
    await submit(); expect(fixture.rpc).toHaveBeenCalledTimes(2);
    expect(container.querySelector('.source-sales')).not.toBeNull();
  });
  it('explains a source-reader timeout without exposing SQL or inventing a comparison', async () => {
    fixture.rpc.mockResolvedValue({ data: null, error: { code: '57014', message: 'canceling statement due to statement timeout' } });
    await render();
    expect(container.querySelector('[role=alert]')?.textContent).toContain('Choose a narrower year, model or sales window');
    expect(container.textContent).toContain('No new comparison was produced');
    expect(container.textContent).not.toContain('canceling statement');
    expect(container.querySelector('.source-sales')).toBeNull();
    expect(fixture.rpc).toHaveBeenCalledTimes(2);
  });
  it('retains the existing all-years action when no source sale qualifies, without rendering an empty price graph', async () => {
    fixture.rpc.mockResolvedValue({ data: evidence(0), error: null }); await render();
    expect(container.querySelector('svg')).toBeNull();
    expect([...container.querySelectorAll('button')].filter(b => b.textContent === 'All recorded model years')).toHaveLength(1);
    expect(container.textContent).not.toContain('50.0 percentile');
  });
  it('pages the whole qualified receipt rather than the ten-lot recent preview without sampling the calculation', async () => {
    const data = evidence(33);
    fixture.rpc.mockResolvedValue({ data, error: null }); await render();
    const section = () => container.querySelector('[aria-label="Qualified sale source records"]')!;
    expect(section().textContent).toContain('Showing 1–25 of 33 source lots');
    expect(section().querySelectorAll('li')).toHaveLength(25);
    expect((await exportedReceipt()).comparison.counts.eligibleSales).toBe(33);
    const next = [...container.querySelectorAll('button')].find(b => b.textContent === 'Next source lots')!;
    await act(async () => next.click());
    expect(section().textContent).toContain('Showing 26–33 of 33 source lots'); expect(section().querySelectorAll('li')).toHaveLength(8);
    expect(next.disabled).toBe(true); expect(fixture.rpc).toHaveBeenCalledTimes(1);
    const previous = [...container.querySelectorAll('button')].find(b => b.textContent === 'Previous source lots')!;
    await act(async () => previous.click()); expect(section().querySelectorAll('li')).toHaveLength(25);
  });

  it('explicitly broadens model years using the same currency, time and subject contract without silently changing the scope', async () => {
    const data = evidence(33), broad = { ...data, query: { ...data.query, year: null }, receipt: { ...data.receipt,
      cohort: { ...data.receipt.cohort, label: 'Synthetic Coupe', basis: 'exact_recorded_year_model_context' } } };
    fixture.rpc.mockResolvedValueOnce({ data: evidence(), error: null }).mockResolvedValueOnce({ data: broad, error: null });
    await render('year=1970&make=Synthetic&model=Coupe&price=5000&as_of=2026-01-01&currency=USD&vehicle_id=subject-id');
    expect(fixture.rpc.mock.calls[0][1].p_year).toBe(1970);
    const button = [...container.querySelectorAll('button')].find(b => b.textContent === 'All recorded model years')!;
    await act(async () => button.click());
    expect(fixture.rpc.mock.calls[1]).toEqual(['valuation_by_ymm', expect.objectContaining({ p_year: null, p_make: 'Synthetic', p_model: 'Coupe',
      p_currency: 'USD', p_event_before: '2026-01-01T00:00:00Z', p_subject_vehicle_id: 'subject-id' })]);
    expect(container.textContent).toContain('All recorded model years · Synthetic Coupe');
    expect(container.textContent).toContain('Related model variants may be absent');
    expect(container.textContent).toContain('generations, condition and equipment are not matched');
    expect((await exportedReceipt()).request.p_year).toBeNull();
    expect(saveButton().disabled).toBe(false); expect(container.textContent).not.toContain('Compare again to apply');
  });

  it('keeps a broader cap failure explicit and does not reinstall or reinterpret the prior narrow receipt', async () => {
    await render(); const prior = await exportedReceipt();
    fixture.rpc.mockResolvedValue({ data: { error: 'Cohort exceeds the 10000-member reader boundary; no sampled percentile is returned.' }, error: null });
    await act(async () => [...container.querySelectorAll('button')].find(b => b.textContent === 'All recorded model years')!.click());
    expect(container.textContent).toContain('10000-member reader boundary'); expect(saveButton().disabled).toBe(true);
    expect(container.textContent).toContain('These records belong to the last completed lookup');
    expect(container.textContent).not.toContain('45.0 percentile'); expect(prior.request.p_year).toBe(1970);
  });

  it('uses the requested older sale window and preserves it when broadening model years', async () => {
    const data = evidence(); data.receipt.event_from = '2010-01-01T00:00:00Z';
    const broad = { ...data, query: { ...data.query, year: null } };
    fixture.rpc.mockResolvedValueOnce({ data, error: null }).mockResolvedValueOnce({ data: broad, error: null });
    await render('year=1970&make=Synthetic&model=Coupe&price=5000&sales_from=2010-01-01');
    expect(fixture.rpc.mock.calls[0][1].p_event_from).toBe('2010-01-01T00:00:00Z');
    expect((await exportedReceipt()).resolvedRequest.p_event_from).toBe('2010-01-01T00:00:00Z');
    await act(async () => [...container.querySelectorAll('button')].find(b => b.textContent === 'All recorded model years')!.click());
    expect(fixture.rpc.mock.calls[1][1]).toMatchObject({ p_year: null, p_event_from: '2010-01-01T00:00:00Z' });
    expect((await exportedReceipt()).request.p_event_from).toBe('2010-01-01T00:00:00Z');
  });

  it('withholds the old percentile when the sale-start date changes until new evidence arrives', async () => {
    await render(); const prior = await exportedReceipt();
    await enter('Sales from (UTC date)', '2010-01-01');
    expect(container.textContent).toContain('Compare again to apply'); expect(saveButton().disabled).toBe(true);
    expect(container.textContent).not.toContain('45.0 percentile');
    const data = evidence(); data.receipt.event_from = '2010-01-01T00:00:00Z';
    fixture.rpc.mockResolvedValue({ data, error: null }); await submit();
    expect((await exportedReceipt()).request.p_event_from).toBe('2010-01-01T00:00:00Z');
    expect(prior.request.p_event_from).toBeNull();
  });

  it('exposes distinct vehicle/capture/source-lot grains, supported ancestry and exact source/vehicle navigation without raw text', async () => {
    const data = evidence(), vehicle = '00000000-0000-4000-8000-000000000001', snapshot = '00000000-0000-4000-8000-000000000002';
    Object.assign(data.receipt.coverage, { dated_source_rows: 16, capture_presentations: 18, qualified_capture_presentations: 12, duplicate_presentations: 2 });
    Object.assign(data.receipt.eligible[0], { vehicleId: vehicle, snapshotId: snapshot, sourceSha256: 'a'.repeat(64),
      snapshotFetchedAt: '2025-06-15T12:00:00Z', snapshotCreatedAt: '2025-06-15T12:05:00Z', parsedAt: '2025-06-16T00:00:00Z',
      sourceVerification: 'per_read_inline_hash_parser', derivedObservationId: null, sourceVehicleEventId: null,
      privateRawText: 'PRIVATE SYNTHETIC TEXT MUST NOT DISPLAY', sourceParser: 'PRIVATE SYNTHETIC PARSER TEXT' });
    fixture.rpc.mockResolvedValue({ data, error: null }); await render();
    expect(container.textContent).toContain('16 dated source vehicle records · 18 linked source captures · 12 qualified capture presentations · 2 duplicate presentations collapsed');
    const records = container.querySelector('[aria-label="Qualified sale source records"]')!;
    expect(records.querySelector(`a[href="/vehicle/${vehicle}"]`)?.textContent).toBe('Vehicle record');
    expect(records.querySelector('a[href="https://bringatrailer.com/listing/synthetic-0/"]')?.textContent).toBe('BaT source');
    await act(async () => container.querySelector<HTMLButtonElement>('.source-sales-records>li:last-child .source-sales-record-name>button')!.click());
    expect(container.querySelector('.source-sales-ancestry')?.textContent).toContain(`Snapshot reference: ${snapshot}`);
    expect(container.querySelector('.source-sales-ancestry')?.textContent).not.toContain('PRIVATE SYNTHETIC');
    expect(container.textContent).toContain(`Snapshot reference: ${snapshot}`);
    expect(container.textContent).toContain('Inline source hash and parser verified'); expect(container.textContent).toContain('snapshot ingested: 2025-06-15 12:05:00.000 UTC');
    expect(container.textContent).toContain('Native sale-event reference: Unknown'); expect(container.textContent).not.toContain('PRIVATE SYNTHETIC');
    expect(container.textContent).toContain('Platform-wide coverage is unknown');
  });

  it('uses only checked canonical BaT source links and reports optional ancestry/clock gaps as unknown', async () => {
    const data = evidence(), row = data.receipt.eligible[0];
    row.sourceUrl = 'https://bringatrailer.com.attacker.invalid/listing/synthetic-0/'; row.unitSource = row.sourceUrl;
    Object.assign(row, { snapshotFetchedAt: 'PRIVATE SYNTHETIC CLOCK TEXT' });
    fixture.rpc.mockResolvedValue({ data, error: null }); await render();
    expect(container.querySelector('a[href*="attacker.invalid"]')).toBeNull(); expect(container.textContent).toContain('Source link unavailable');
    expect(container.textContent).toContain('Verification ancestry unavailable'); expect(container.textContent).toContain('Snapshot reference: Unknown');
    expect(container.textContent).not.toContain('PRIVATE SYNTHETIC CLOCK'); expect(container.textContent).toContain('Source capture: Unknown');
    expect(container.textContent).toContain('Unknown dated source vehicle records');
  });

  it('accepts the additive all-years basis and typed episode ancestry without requiring it on legacy rows', async () => {
    const data = evidence(), broad = { ...data, query: { ...data.query, year: null }, receipt: { ...data.receipt,
      cohort: { ...data.receipt.cohort, label: 'Synthetic Coupe', basis: 'exact_recorded_make_model_context_all_years' } } };
    Object.assign(broad.receipt.coverage, { typed_sale_episode_links: 1 });
    const event = '00000000-0000-4000-8000-000000000004';
    Object.assign(broad.receipt.eligible[0], { sourceVehicleEventId: event, sourceEpisodeAncestry: 'canonical_current_context_verified',
      sourceParser: 'batParser:1.0.0_sale_grammar_with_ambiguity_refusal', admissionParser: 'batParser:source_sale_qualification_v1' });
    fixture.rpc.mockResolvedValue({ data: broad, error: null }); await render('make=Synthetic&model=Coupe&price=5000&currency=USD');
    expect(container.textContent).toContain('Related model variants may be absent');
    expect(container.textContent).toContain('1 qualified source lots have revalidated native sale-event links');
    expect(container.textContent).toContain(`Native sale-event reference: ${event}`);
    expect(container.textContent).toContain('current canonical sale-event link verified');
    expect(container.textContent).toContain('admission parser: batParser:source_sale_qualification_v1');
    expect(container.textContent).toContain('Native episode ancestry: Unestablished'); expect(fixture.rpc).toHaveBeenCalledTimes(1);
  });

  it('retains distinct sale episodes on one vehicle while collapsing repeated captures of the same source lot', async () => {
    const data = evidence(), vehicle = '00000000-0000-4000-8000-000000000003';
    data.receipt.eligible[0].vehicleId = vehicle; data.receipt.eligible[1].vehicleId = vehicle;
    data.receipt.eligible.push({ ...data.receipt.eligible[0], sourceUrl: 'http://www.bringatrailer.com/listing/SYNTHETIC-0/?ref=synthetic#result' });
    fixture.rpc.mockResolvedValue({ data, error: null }); await render();
    const section = container.querySelector('[aria-label="Qualified sale source records"]')!;
    expect(section.querySelectorAll('li')).toHaveLength(10);
    expect(section.querySelectorAll(`a[href="/vehicle/${vehicle}"]`)).toHaveLength(2);
    expect((await exportedReceipt()).comparison.counts.eligibleSales).toBe(10);
    expect(section.textContent).toContain('Showing 1–10 of 10 source lots');
  });

  it('connects each source amount with the candidate position locally without a new query', async () => {
    await render(); const section = container.querySelector('[aria-label="Qualified sale source records"]')!;
    expect([...section.querySelectorAll('li')].filter(li => li.textContent?.includes('Lower than candidate'))).toHaveLength(4);
    expect([...section.querySelectorAll('li')].filter(li => li.textContent?.includes('Equal to candidate'))).toHaveLength(1);
    await enter('Amount reference', '8000');
    expect([...section.querySelectorAll('li')].filter(li => li.textContent?.includes('Lower than candidate'))).toHaveLength(7);
    expect([...section.querySelectorAll('li')].filter(li => li.textContent?.includes('Equal to candidate'))).toHaveLength(1);
    expect(fixture.rpc).toHaveBeenCalledTimes(1);
  });

  it('uses a validated episode receipt to retain prior subject resales and exclude the exact sale across aliases', async () => {
    const data = evidence(), vehicle = '00000000-0000-4000-8000-000000000003';
    data.receipt.eligible[0].vehicleId = vehicle;
    const source = 'https://bringatrailer.com/listing/synthetic-current/';
    data.receipt.eligible.push({ ...data.receipt.eligible[1], vehicleId: 'alias', sourceUrl: source, unitSource: source });
    Object.assign(data.receipt, { sale_population_basis: 'source_qualified_episodes_of_current_public_members',
      subject: { vehicle_id: vehicle, source_key: 'bringatrailer.com/listing/synthetic-current', source_url: source, exclusion_basis: 'exact_source_episode' } });
    fixture.rpc.mockResolvedValue({ data, error: null }); await render(`year=1970&make=Synthetic&model=Coupe&price=5000&vehicle_id=${vehicle}`);
    const result = await exportedReceipt();
    expect(result.comparison.counts.eligibleSales).toBe(10);
    expect(result.comparison.percentile).toBe(45);
    expect(result.comparison.eligible.some((r: any) => r.vehicleId === vehicle)).toBe(true);
    expect(result.comparison.excluded).toContainEqual(expect.objectContaining({ reason: 'subject', sourceKey: 'bringatrailer.com/listing/synthetic-current' }));
    expect(container.querySelector('[aria-label="Source-qualified sale graph"]')?.querySelectorAll('.source-sales-records>li')).toHaveLength(10);
    expect(container.textContent).toContain('earlier resales can count for the same vehicle');
    expect(container.textContent).not.toContain('Current recorded sale per vehicle');
  });

  it('withholds an unknown or mismatched subject episode without hiding the source records', async () => {
    const vehicle = '00000000-0000-4000-8000-000000000003';
    for (const subject of [
      { vehicle_id: vehicle, source_key: null, source_url: null, exclusion_basis: 'unestablished' },
      { vehicle_id: vehicle, source_key: 'bringatrailer.com/listing/wrong', source_url: 'https://bringatrailer.com/listing/synthetic-0/', exclusion_basis: 'exact_source_episode' },
    ]) {
      const data = evidence(); data.receipt.eligible[0].vehicleId = vehicle;
      Object.assign(data.receipt, { sale_population_basis: 'source_qualified_episodes_of_current_public_members', subject });
      fixture.rpc.mockResolvedValue({ data, error: null });
      await render(`year=1970&make=Synthetic&model=Coupe&price=5000&vehicle_id=${vehicle}`); await submit();
      const result = await exportedReceipt();
      expect(result.comparison.counts.eligibleSales).toBe(10);
      expect(result.comparison.percentile).toBeNull();
      expect(result.comparison.reasons).toContain('subject_episode_unknown');
      expect(container.textContent).toContain('exact comparison sale is unestablished');
      expect([...container.querySelectorAll('[role="status"]')].find(e => e.textContent?.includes('exact comparison sale'))?.closest('details')).toBeNull();
      expect(container.querySelector('[aria-label="Qualified sale source records"]')?.querySelectorAll('li')).toHaveLength(10);
    }
  });

  it('preserves legacy vehicle exclusion when an episode contract is absent', async () => {
    const data = evidence(), vehicle = '00000000-0000-4000-8000-000000000003';
    data.receipt.eligible[0].vehicleId = vehicle;
    fixture.rpc.mockResolvedValue({ data, error: null }); await render(`year=1970&make=Synthetic&model=Coupe&price=5000&vehicle_id=${vehicle}`);
    expect((await exportedReceipt()).comparison.counts.eligibleSales).toBe(9);
    expect(container.textContent).toContain('Current recorded sale per vehicle');
  });

  it('loads the declared currency/date/subject contract and explains the full denominator and unmatched condition', async () => {
    await render('year=1970&make=Synthetic&model=Coupe&price=5000&as_of=2026-01-01&currency=USD&vehicle_id=subject-id');
    expect(fixture.rpc).toHaveBeenCalledWith('valuation_by_ymm',expect.objectContaining({ p_event_before: '2026-01-01T00:00:00Z', p_currency: 'USD', p_subject_vehicle_id: 'subject-id' }));
    expect(container.textContent).toContain('45.0 percentile');
    expect(container.textContent).toContain('10 qualified source lots from 20 public cohort records');
    expect(container.textContent).toContain('Condition and equipment remain unmatched');
    expect(container.textContent).toContain('Earlier sales discovered later');
    expect(container.textContent).toContain('actual snapshot ingestion');
    expect(container.textContent).toContain('when the verified sale receipt arrived');
    expect(container.textContent).toContain('10 verified inline source lots · 0 admitted archived source lots');
    expect(container.textContent).toContain('4 lower · 1 equal · 5 higher');
    expect(container.textContent).toContain('condition at sale');
  });

  it('recomputes candidate prices locally from the same evidence, without another query', async () => {
    await render(); await enter('Amount reference','8000');
    expect(container.textContent).toContain('75.0 percentile'); expect(fixture.rpc).toHaveBeenCalledTimes(1);
    expect(container.textContent).toContain('7 lower · 1 equal · 2 higher');
  });

  it('refuses to reinterpret old USD results after currency or cohort edits', async () => {
    await render();
    const select = container.querySelector('select')!;
    await act(async () => { select.value='EUR'; select.dispatchEvent(new Event('change',{ bubbles: true })); });
    expect(container.textContent).toContain('Compare again to apply the changed cohort, currency, date or vehicle');
    expect(container.textContent).not.toContain('45.0 percentile');
    expect(container.textContent).toContain('$5,500'); expect(container.textContent).not.toContain('€5,500');
  });

  it('keeps insufficient source coverage unknown instead of a zero value or a fairness verdict', async () => {
    fixture.rpc.mockResolvedValue({ data: evidence(9), error: null }); await render();
    expect(container.textContent).toContain('Price percentile unavailable');
    expect(container.textContent).toContain('At least 10 qualified sales');
    expect(container.textContent).toContain('Aggregate prices are withheld');
    expect(container.textContent).not.toContain('$0'); expect(container.textContent).not.toContain('sold soft');
  });

  it('withholds the legacy unrestricted response and cap-truncated statistics', async () => {
    fixture.rpc.mockResolvedValue({ data: { query: {}, stats: { sold_count: 100,median: 12345 }, comparables: [] }, error: null }); await render();
    expect(container.textContent).toContain('Qualified sale evidence is unavailable');
    expect(container.textContent).not.toContain('$12,345');
    await act(async () => root.unmount()); root=createRoot(container);
    fixture.rpc.mockResolvedValue({ data: { error: 'Cohort exceeds the 10000-member reader boundary', stats: null }, error: null }); await render();
    expect(container.textContent).toContain('10000-member reader boundary');
    expect(container.querySelector('[aria-label="Sale comparison evidence"]')).toBeNull();
  });

  it('exports evaluated request and resolved receipt while candidate-only changes preserve the source universe and cutoff', async () => {
    await render(); const first=await exportedReceipt(); await enter('Amount reference','8000'); const next=await exportedReceipt();
    expect(next.request).toEqual(first.request);
    expect(next.request).toMatchObject({ p_year: 1970,p_make: 'Synthetic',p_model: 'Coupe',p_price: null,p_evidence_as_of: null });
    expect(next.resolvedRequest).toMatchObject({ p_event_from: '2024-01-01T00:00:00Z',p_event_before: '2026-01-01T00:00:00Z',p_evidence_as_of: '2026-01-02T00:00:00Z' });
    expect(next.sourceReceipt).toEqual(first.sourceReceipt);
    expect(next.comparison.eligible).toEqual(first.comparison.eligible);
    expect(first.comparison.subject.amount).toBe(5000); expect(next.comparison.subject.amount).toBe(8000);
    expect(first.comparison.percentile).toBe(45); expect(next.comparison.percentile).toBe(75);
    expect(next.comparison.evidenceAsOf).toBe(first.comparison.evidenceAsOf); expect(fixture.rpc).toHaveBeenCalledTimes(1);
  });

  it('withholds a prior subject receipt after same-component URL navigation and binds the next export to the new subject', async () => {
    const query='year=1970&make=Synthetic&model=Coupe&price=5000&as_of=2026-01-01&currency=USD';
    await render(`${query}&vehicle_id=00000000-0000-4000-8000-000000000001`); const first=await exportedReceipt();
    await act(async () => navigate(`/valuation?${query}&vehicle_id=00000000-0000-4000-8000-000000000002`));
    expect(container.textContent).not.toContain('45.0 percentile'); expect(saveButton().disabled).toBe(true);
    await submit(); const next=await exportedReceipt();
    expect(next.request.p_subject_vehicle_id).toBe('00000000-0000-4000-8000-000000000002');
    expect(next.comparison.subject.vehicleId).toBe(next.request.p_subject_vehicle_id);
    expect(first.request.p_subject_vehicle_id).toBe('00000000-0000-4000-8000-000000000001');
  });

  it.each(['success','error'])('does not let late request A %s replace newer completed request B or its export', async outcome => {
    const a=deferred(),b=deferred(); fixture.rpc.mockReturnValueOnce(a.promise).mockReturnValueOnce(b.promise);
    await render('year=1970&make=Synthetic&model=Coupe&price=5000&as_of=2026-01-01&currency=USD&vehicle_id=subject-a');
    await act(async () => navigate('/valuation?vehicle_id=subject-b'));
    expect((container.querySelector('button[type="submit"]') as HTMLButtonElement).disabled).toBe(false);
    await submit(); await act(async () => b.resolve({ data: evidence(11),error: null }));
    const before=await exportedReceipt();
    await act(async () => { if (outcome==='success') a.resolve({ data: evidence(),error: null }); else a.reject(new Error('Old A failure')); });
    const after=await exportedReceipt();
    expect(after.request).toEqual(before.request); expect(after.sourceReceipt).toEqual(before.sourceReceipt);
    expect(after.request.p_subject_vehicle_id).toBe('subject-b');
    expect(container.textContent).toContain('11 qualified source lots'); expect(container.textContent).not.toContain('Old A failure');
  });

  it('keeps newer B loading when A completes first, without installing an A receipt', async () => {
    const a=deferred(),b=deferred(); fixture.rpc.mockReturnValueOnce(a.promise).mockReturnValueOnce(b.promise);
    await render('year=1970&make=Synthetic&model=Coupe&price=5000&vehicle_id=subject-a');
    await act(async () => navigate('/valuation?vehicle_id=subject-b')); await submit();
    await act(async () => a.resolve({ data: evidence(),error: null }));
    expect(container.textContent).toContain('Looking'); expect((container.querySelector('button[type="submit"]') as HTMLButtonElement).disabled).toBe(true);
    expect(container.querySelector('[aria-label="Sale comparison evidence"]')).toBeNull();
    await act(async () => b.resolve({ data: evidence(11),error: null })); expect(container.textContent).toContain('11 qualified source lots');
  });

  it('keeps edited form inputs out of old exports and preserves saved receipt A across a later refresh', async () => {
    await render(); const first=await exportedReceipt(); const preserved=structuredClone(first);
    await enter('Make','Changed'); expect(saveButton().disabled).toBe(true); await act(async () => saveButton().click()); expect(exports).toHaveLength(1);
    const next=evidence(11); next.query.make='Changed'; next.receipt.evidence_as_of='2026-01-04T00:00:00Z'; next.receipt.computed_at='2026-01-05T00:00:00Z';
    fixture.rpc.mockResolvedValue({ data: next,error: null }); await submit(); const saved=await exportedReceipt();
    expect(saved.request.p_make).toBe('Changed'); expect(saved.sourceReceipt.evidence_as_of).toBe('2026-01-04T00:00:00Z');
    expect(saved.comparison.evidenceAsOf).toBe(saved.sourceReceipt.evidence_as_of); expect(first).toEqual(preserved);
    expect(container.textContent).toContain('Save this receipt to keep this calculation');
  });

  it('withholds a response whose returned context disagrees with the evaluated request', async () => {
    fixture.rpc.mockResolvedValue({ data: evidence(10,'EUR'),error: null }); await render();
    expect(container.textContent).toContain('Returned evidence does not match');
    expect(container.querySelector('[aria-label="Sale comparison evidence"]')).toBeNull();
  });
});
