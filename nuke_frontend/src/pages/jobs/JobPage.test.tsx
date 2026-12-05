// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { MemoryRouter, Route, Routes } from 'react-router-dom';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const fixture = vi.hoisted(() => ({ readers: {} as Record<string, unknown>, rpc: vi.fn() }));
const auth = vi.hoisted(() => ({ user: null as {id:string} | null, loading: false }));
vi.mock('../../hooks/useAuth', () => ({useAuth: () => auth}));
vi.mock('../../hooks/useIsMobile', () => ({ useIsMobile: () => false }));
vi.mock('../../lib/supabase', () => ({ supabase: { rpc: fixture.rpc } }));
import JobPage from './JobPage';
import ResearchWorkEvidence from '../settings/ResearchWorkEvidence';

const WO = '00000000-0000-4000-a000-0000000000aa';
const visitor = { context: 'visitor', slots: [], actions: [], money_visible: false, party: false };
const header = { work_order_id: WO, display_title: 'Synthetic exhaust job', vehicle_id: '00000000-0000-4000-a000-0000000000bb',
  vehicle_label: { year: 1983, make: 'GMC', model: 'K2500', text: '1983 GMC K2500' }, request_source_label: 'Requested on the web', as_of: '2026-10-19T19:00:00Z' };

function path(viewer: object) {
  return { ...header, viewer, stages: {
    intake: { state: 'recorded', gaps: [], inconsistencies: [], created_at: '2026-03-19T15:31:54Z', scope_stated: true,
      customer_email: 'private@example.test', customer_phone: '555-0100' },
    inspection: { state: 'absent', gaps: ['no_inspection_requirement'], inconsistencies: [] },
    plan: { state: 'partial', gaps: ['operations_without_requirements'], inconsistencies: [], operations: 3 },
    terms: { state: 'partial', gaps: ['no_approval_clock'], inconsistencies: [] },
    execution: { state: 'recorded', gaps: [], inconsistencies: [] },
    completion: { state: 'status_only', gaps: [], inconsistencies: ['done_status_without_completion_clock'] },
    accounting: { state: 'withheld', gaps: [], inconsistencies: [], visibility: 'parties_only' },
  } };
}

function invoices(viewer: object, payments: unknown) {
  return { ...header, viewer, current_invoice_id: 'inv-1', payments, reconciliation: { state: 'open', balance_due: 777.77, currency: 'USD' },
    invoices: [{ invoice_id: 'inv-1', version: 1, current: true, currency: 'USD', total: 1590, issued_at: '2026-04-01T00:00:00Z',
      issuer: { kind: 'user', handle: 'mechanic1', name: 'Private Person' }, lines: [{ line: 1, description: 'Header fabrication', line_total: 1590 }] }] };
}

function quotes(viewer: object) {
  return { ...header, viewer, coverage: { quote_versions: 1, versions_with_current_source: 1 },
    acceptance: { state: 'not_accepted' }, release_conditions: { declared_by: 'platform_standard' },
    current_quote: { quote_id: 'q-1', version: 1, quote_hash: 'h'.repeat(64), quoting_party: { kind: 'organization', name: 'Example Shop' },
      lines: [{ ref_kind: 'labor', description: 'Fabricate headers', pricing_basis: 'hourly', amount: 150, currency: 'USD', quantity: 8 }],
      totals_by_currency: [{ currency: 'USD', total: 1200, complete: true }], release_conditions: [{ kind: 'customer_completion_sign' }] } };
}

let root: Root, host: HTMLDivElement;
beforeEach(() => {
  auth.user = null; auth.loading = false;
  (globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;
  fixture.readers = {};
  fixture.rpc.mockReset();
  fixture.rpc.mockImplementation((name: string) => Promise.resolve(
    name in fixture.readers ? { data: fixture.readers[name], error: null } : { data: { ...header, viewer: visitor }, error: null }));
  host = document.createElement('div'); document.body.appendChild(host); root = createRoot(host);
});
afterEach(async () => { await act(async () => root.unmount()); host.remove(); });

async function render() {
  await act(async () => root.render(<MemoryRouter initialEntries={[`/jobs/${WO}`]}><Routes><Route path="/jobs/:workOrderId" element={<JobPage />} /></Routes></MemoryRouter>));
  await act(async () => { await new Promise(r => setTimeout(r, 0)); });
}

it('opens a retained build on its work context and preserves the source job and stage tools under disclosure', async () => {
  auth.user = { id: 'synthetic-viewer' };
  fixture.readers.work_order_job_path_read = { ...path(visitor), retained_work: { visibility: 'included', scope_entries: [],
    responsibility_reports: [{ binding_id: 'binding', provider_actor_id: 'actor', provider_label: 'Technician', client_label: 'Client',
      source_observation_id: 'report', reported_at: '2026-07-01', payment_state: 'paid_in_full', delivery_state: 'reported_owed', assurance: 'retained_report' }] } };
  await render();
  expect(host.querySelector('h1')?.textContent).toBe('1983 GMC K2500');
  expect(host.textContent).toContain('Technician owes Client delivery');
  const administration = host.querySelector('.job-administration')!;
  expect(administration.hasAttribute('open')).toBe(false);
  expect(administration.textContent).toContain('Source job: Synthetic exhaust job');
  expect(administration.querySelectorAll('.job-rail__cell')).toHaveLength(7);
});

describe('JobPage for a visitor', () => {
  it('renders the header, the seven-stage rail, gaps and conflicts in trade language', async () => {
    fixture.readers.work_order_job_path_read = path(visitor);
    await render();
    const text = host.textContent ?? '';
    expect(host.querySelector('h1')?.textContent).toBe('Synthetic exhaust job');
    expect(text).toContain('1983 GMC K2500');
    expect(host.querySelectorAll('.job-rail__cell')).toHaveLength(7);
    for (const title of ['Request', 'Inspection', 'Plan & estimate', 'Quote & terms', 'Work', 'Completion', 'Invoice & payment']) expect(text).toContain(title);
    expect(text).toContain("What's missing");
    expect(text).toContain('No inspection requested');
    expect(text).toContain('Quote not accepted yet');
    expect(text).toContain('Marked done, but no completion date');
    expect(host.querySelector('.job-rail__cell--conflicting')).not.toBeNull();
    expect(text).toContain('Payments are shown to the people on this job');
    expect(text).toContain('2 of 7 stages recorded');
  });

  it('renders no personal contact field or private name, even when a reader sends one', async () => {
    fixture.readers.work_order_job_path_read = path(visitor);
    fixture.readers.work_order_invoices_read = invoices(visitor, null);
    await render();
    const html = host.innerHTML;
    for (const leak of ['private@example.test', '555-0100', 'Private Person']) expect(html).not.toContain(leak);
    expect(host.textContent).toContain('@mechanic1');
  });

  it('hides payments and balances from a non-party even when the reader sent them', async () => {
    fixture.readers.work_order_job_path_read = path(visitor);
    fixture.readers.work_order_invoices_read = invoices(visitor, [{ witness_side: 'payee', amount: 812.34, currency: 'USD', paid_at: '2026-04-02T00:00:00Z' }]);
    await render();
    const text = host.textContent ?? '';
    expect(text).toContain('$1,590.00');
    expect(text).not.toContain('812.34');
    expect(text).not.toContain('777.77');
    expect(text).toContain('Payments and balances are shown to the people on this job.');
  });

  it('shows payments to a party the server opened money for', async () => {
    const party = { ...visitor, context: 'client', slots: ['customer'], money_visible: true, party: true };
    fixture.readers.work_order_job_path_read = path(party);
    fixture.readers.work_order_invoices_read = invoices(party, [{ witness_side: 'payee', amount: 812.34, currency: 'USD', paid_at: '2026-04-02T00:00:00Z' }]);
    await render();
    expect(host.textContent).toContain('$812.34');
    expect(host.textContent).toContain('$777.77');
  });

  it('explains an unavailable job instead of rendering an empty page', async () => {
    fixture.rpc.mockImplementation(() => Promise.resolve({ data: null, error: { message: 'Work order unavailable', code: 'P0001' } }));
    await render();
    expect(host.querySelector('h1')?.textContent).toBe('Job unavailable');
    expect(host.textContent).toContain("This isn't public, or it doesn't exist.");
  });
});

describe('Sign actions', () => {
  it('offers no action to a visitor', async () => {
    fixture.readers.work_order_job_path_read = path(visitor);
    fixture.readers.work_order_quotes_read = quotes(visitor);
    await render();
    expect(host.querySelector('.job-sign')).toBeNull();
    expect(host.textContent).toContain('Fabricate headers');
    expect(host.textContent).toContain('$150.00 / hour × 8');
  });

  it('accepts a quote only after review and confirm, passing back exactly the server arguments', async () => {
    const customer = { ...visitor, context: 'client', slots: ['customer'], party: true,
      actions: [{ action: 'accept_quote', rpc: 'accept_work_order_quote', args: { p_quote_id: 'q-1', p_quote_hash: 'h'.repeat(64) } }] };
    fixture.readers.work_order_job_path_read = path({ ...visitor, context: 'client', slots: ['customer'], party: true });
    fixture.readers.work_order_quotes_read = quotes(customer);
    fixture.readers.accept_work_order_quote = { quote_version: 1 };
    await render();
    const sign = host.querySelector('.job-sign') as HTMLElement;
    expect(sign.textContent).toContain('Accept quote');
    expect(fixture.rpc).not.toHaveBeenCalledWith('accept_work_order_quote', expect.anything());
    await act(async () => (sign.querySelector('button') as HTMLButtonElement).click());
    expect(sign.textContent).toContain('Signing says');
    expect(sign.textContent).toContain('It does not say');
    expect(sign.textContent).toContain('No money moves');
    const confirm = [...sign.querySelectorAll('button')].find(b => b.textContent?.startsWith('Sign:')) as HTMLButtonElement;
    await act(async () => confirm.click());
    expect(fixture.rpc).toHaveBeenCalledWith('accept_work_order_quote', { p_quote_id: 'q-1', p_quote_hash: 'h'.repeat(64) });
  });

  it('opens the inspection form on demand without submitting a finding', async () => {
    const inspector = { ...visitor, context: 'provider', slots: ['inspector'], party: true,
      actions: [{ action: 'record_findings', rpc: 'synthetic_inspection_writer', args: { p_work_order_id: WO } }] };
    fixture.readers.work_order_job_path_read = path(inspector);
    fixture.readers.work_order_inspection_read = { ...header, viewer: inspector, inspections: [] };
    await render();
    expect(host.querySelector('[role="dialog"]')).toBeNull();
    const button = [...host.querySelectorAll<HTMLButtonElement>('.job-sign button')].find(b => /findings/i.test(b.textContent ?? ''));
    expect(button).toBeDefined();
    await act(async () => { button!.click(); await import('./InspectionSheets'); });
    expect(document.querySelector('[role="dialog"]')?.textContent).toMatch(/finding/i);
    expect(fixture.rpc).not.toHaveBeenCalledWith('synthetic_inspection_writer', expect.anything());
  });

  it('sends steps the web has no sheet for to the app', async () => {
    const inspector = { ...visitor, context: 'provider', slots: ['inspector'], party: true,
      actions: [{ action: 'sign_a_future_step', rpc: 'future_writer', args: { p_work_order_id: WO } }] };
    fixture.readers.work_order_job_path_read = path(inspector);
    fixture.readers.work_order_inspection_read = { ...header, viewer: inspector, inspections: [{ work_order_id: WO, inspection_type: 'pre_purchase', checklist: [] }] };
    await render();
    expect(host.textContent).toContain('Open the Nuke app to do this');
    expect([...host.querySelectorAll('.job-sign button')]).toHaveLength(0);
  });
});

describe('offers from a business', () => {
  it('shows the organization name and its Claimed on Nuke badge for a verified claimant offer', async () => {
    fixture.readers.work_order_job_path_read = path(visitor);
    fixture.readers.work_order_offers_read = { ...header, viewer: visitor, accepted_providers: [], requirements: [{ requirement_id: 'req-1', requirement_kind: 'skill', description: 'Radiator recore',
      offers: [{ offer_id: 'o1', offer_kind: 'organization', offer_rung: 'verified_claimant', provider: { kind: 'organization', organization_id: 'org-2', name: 'Summit Racing', on_nuke: 'Claimed on Nuke', evidence_rung: 'verified_claimant' },
        terms: { lines: [] }, acceptance: { state: 'not_accepted' }, co_signs: [] }] }] };
    await render();
    const offer = host.querySelector('.job-offer') as HTMLElement;
    expect(offer.textContent).toContain('Summit Racing · Claimed on Nuke');
    expect(offer.textContent).toContain('The business, by someone verified to run it');
  });
});

describe('JobPage on a direct load', () => {
  it('paints the header from the payload the edge middleware embedded while its own reads are pending', async () => {
    const script = document.createElement('script');
    script.type = 'application/json';
    script.id = 'nuke-job-header';
    script.textContent = JSON.stringify({ work_order_id: WO, display_title: 'Synthetic exhaust job', vehicle_label: { text: '1983 GMC K2500' },
      vehicle_id: header.vehicle_id, request_source_label: 'Requested on the web', stages: { intake: 'recorded' } });
    document.head.appendChild(script);
    fixture.rpc.mockImplementation(() => new Promise(() => {}));
    await render();
    expect(host.querySelector('h1')?.textContent).toBe('Synthetic exhaust job');
    expect(host.textContent).toContain('1983 GMC K2500');
    expect(host.textContent).toContain("Loading the job's record");
    script.remove();
  });

  it('ignores a payload for a different job', async () => {
    const script = document.createElement('script');
    script.type = 'application/json';
    script.id = 'nuke-job-header';
    script.textContent = JSON.stringify({ work_order_id: 'other', display_title: 'Someone else' });
    document.head.appendChild(script);
    fixture.rpc.mockImplementation(() => new Promise(() => {}));
    await render();
    expect(host.querySelector('h1')?.textContent).toBe('Loading the job…');
    script.remove();
  });
});

it('clears party-only reads immediately when the viewer changes and preserves same-viewer results', async () => {
  auth.user = {id:'viewer-a'};
  const party = {...visitor, context:'party', slots:['performer'], party:true, money_visible:true};
  fixture.readers.work_order_job_path_read = path(party);
  fixture.readers.work_order_invoices_read = invoices(party, [{witness_side:'payee', amount:812.34, currency:'USD'}]);
  await render(); expect(host.textContent).toContain('812.34');
  const readCount = fixture.rpc.mock.calls.length;
  auth.user = {id:'viewer-a'};
  await render(); expect(fixture.rpc).toHaveBeenCalledTimes(readCount);
  auth.user = null;
  fixture.rpc.mockImplementation(() => new Promise(() => {}));
  await render();
  expect(host.textContent).not.toContain('812.34'); expect(host.textContent).not.toContain('777.77');
  expect(host.querySelector('[aria-busy="true"]')).not.toBeNull();
});

it('ignores a former viewer response that arrives after the public viewer mounts', async () => {
  auth.user = {id:'viewer-a'};
  const pending: ((value:unknown)=>void)[] = [];
  fixture.rpc.mockImplementation(() => new Promise(resolve => pending.push(resolve)));
  await render(); auth.user = null;
  fixture.rpc.mockResolvedValue({data:path(visitor),error:null}); await render();
  await act(async()=>{ for(const finish of pending) finish({data:{...path({...visitor,party:true}),display_title:'PRIVATE LATE JOB'},error:null}); });
  expect(host.textContent).not.toContain('PRIVATE LATE JOB'); expect(host.querySelector('h1')?.textContent).toBe('Synthetic exhaust job');
});

it('opens job administration and focuses the exact requested specification from a research record', async () => {
  const field = '10000000-0000-4000-8000-000000000007';
  fixture.readers.work_order_job_path_read = { ...path(visitor), retained_work: {
    visibility: 'included', responsibility_reports: [], scope_entries: [{scope_entry_id: 'fixture', label: 'Fixture work'}],
  } };
  fixture.readers.work_order_operations_read = { ...header, operations: [{
    id: 'operation', task_type: 'fabricate', line_number: 3, specifications: [
      { id: field, specification_stage: 'requested', process_key: 'welding.tig' },
      { id: '10000000-0000-4000-8000-000000000008', specification_stage: 'reported_performed', process_key: 'welding.mig' },
    ],
  }] };
  const original = HTMLElement.prototype.scrollIntoView;
  const scroll = vi.fn();
  HTMLElement.prototype.scrollIntoView = scroll;
  try {
    const witness = {
      vehicle_id: header.vehicle_id, work_order_id: WO, operation_id: '10000000-0000-4000-8000-000000000003',
      specification_id: field, kind: 'requested_spec_conflict', direction: 'against', strength: 'corroborating',
      viewer_is_performer: true, public_job: true, process_key: 'welding.tig', capabilities: ['welding_tig'],
      compared_performed: [{ specification_id: '10000000-0000-4000-8000-000000000008', process_key: 'welding.mig' }],
    };
    await act(async () => root.render(<MemoryRouter initialEntries={['/study']}><Routes>
      <Route path="/study" element={<ResearchWorkEvidence vehicles={[{vehicle_id:header.vehicle_id,title:'Fixture truck'}]}
        evidence={{total_witnesses:1,witnesses:[witness]}} />} />
      <Route path="/jobs/:workOrderId" element={<JobPage />} />
    </Routes></MemoryRouter>));
    const link = [...host.querySelectorAll('a')].find(a => a.textContent === 'Open requested specification')!;
    await act(async () => link.click());
    await act(async () => { await new Promise(r => setTimeout(r, 0)); });
    const exact = document.getElementById('job-specification-' + field);
    expect(exact?.textContent).toContain('welding.tig (requested)');
    expect(exact?.closest('details')?.open).toBe(true);
    expect(document.activeElement).toBe(exact);
    expect(scroll).toHaveBeenCalled();
  } finally {
    HTMLElement.prototype.scrollIntoView = original;
  }
});
