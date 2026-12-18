// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { workingBrief } from '../market/fieldNoteFile';
import VehicleWorkingConcepts from './VehicleWorkingConcepts';

const rpc = vi.hoisted(() => vi.fn());
vi.mock('../../lib/supabase', () => ({ supabase: { rpc } }));
const car = '11111111-1111-4111-a111-111111111111';
const builder = '22222222-2222-4222-a222-222222222222';
const initial = { can_publish: true, own_head: null, proposals: [] };
let host: HTMLDivElement, root: Root;

beforeEach(() => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true);
  host = document.createElement('div');
  document.body.append(host);
  root = createRoot(host);
  rpc.mockReset();
});
afterEach(async () => { await act(async () => root.unmount()); host.remove(); });

async function render(accountId?: string, fragment = '#working-concepts') {
  await act(async () => root.render(<MemoryRouter initialEntries={['/vehicle/' + car + fragment]}>
    <VehicleWorkingConcepts key={accountId ?? 'guest'} vehicleId={car} accountId={accountId}/>
  </MemoryRouter>));
}
function button(text: string) {
  const result = [...host.querySelectorAll('button')].find(b => b.textContent === text);
  if (!result) throw Error('Missing button ' + text);
  return result;
}
async function click(name: string) { await act(async () => button(name).click()); }
async function importFile(body: string) {
  const input = host.querySelector('input[type="file"]')!;
  const file = new File([body], 'working-brief.md', { type: 'text/markdown' });
  Object.defineProperty(file, 'arrayBuffer', { value: async () => new TextEncoder().encode(body).buffer });
  Object.defineProperty(input, 'files', { configurable: true, value: [file] });
  await act(async () => input.dispatchEvent(new Event('change', { bubbles: true })));
}

describe('Working concept on the vehicle profile', () => {
  it('imports locally, publishes explicitly, lets a visitor read and follows confirmed withdrawal', async () => {
    const body = '# Front-end study\n\n## Geometry\nKeep original proportions.\n![private rendering](https://private.invalid/render.png)\n<script>void 0</script>\n';
    const proposal = { id: 'revision-one', title: 'Front-end study', brief: body, published_at: '2026-12-02T10:00:00Z', public_author_id: builder, public_author_name: 'Builder' };
    const published = { ...initial, own_head: { id: proposal.id, published: true }, proposals: [proposal] };
    rpc.mockResolvedValueOnce({ data: initial });
    await render(builder);
    await click('Publish a concept');
    await importFile(body);
    expect(rpc).toHaveBeenCalledTimes(1);
    expect(host.querySelector('textarea')?.value).toBe(body);
    rpc.mockResolvedValueOnce({ data: proposal.id }).mockResolvedValueOnce({ data: published });
    await click('Publish working concept');
    expect(rpc).toHaveBeenCalledWith('publish_vehicle_working_concept', { p_vehicle_id: car, p_expected_author: builder,
      p_expected_revision: null, p_title: 'Front-end study', p_brief: body, p_withdraw: false });
    expect(host.querySelector('article time')).toBeTruthy();
    expect(host.querySelector('article img, article script')).toBeNull();
    expect(host.querySelector('article .vehicle-working-concept-byline a')?.getAttribute('href')).toBe('/profile/' + builder);
    rpc.mockResolvedValueOnce({ data: { ...published, can_publish: false, own_head: null } });
    await render(undefined);
    expect(host.textContent).toContain('Keep original proportions.');
    expect(host.textContent).not.toContain('Withdraw concept');
    rpc.mockResolvedValueOnce({ data: published });
    await render(builder);
    await click('Withdraw concept');
    expect(rpc.mock.calls.filter(([name]) => name === 'publish_vehicle_working_concept')).toHaveLength(1);
    rpc.mockResolvedValueOnce({ data: 'withdrawn' }).mockResolvedValueOnce({ data: initial });
    await click('Confirm withdrawal');
    expect(rpc).toHaveBeenCalledWith('publish_vehicle_working_concept', { p_vehicle_id: car, p_expected_author: builder,
      p_expected_revision: proposal.id, p_title: null, p_brief: null, p_withdraw: true });
    expect(host.textContent).not.toContain('Keep original proportions.');
  });

  it('keeps the edited and confirmed revisions pinned across a foreground refresh', async () => {
    const first = { id: 'A', title: 'Grille', brief: 'Original layout', published_at: '2026-12-02T10:00:00Z', public_author_id: builder, public_author_name: 'Builder' };
    const second = { ...first, id: 'B', brief: 'Newer layout' };
    const third = { ...second, id: 'C', brief: 'Third layout' };
    const read = (proposal: typeof first) => ({ ...initial, own_head: { id: proposal.id, published: true }, proposals: [proposal] });
    const foreground = async (proposal: typeof first) => {
      rpc.mockResolvedValueOnce({ data: read(proposal) });
      await act(async () => window.dispatchEvent(new PageTransitionEvent('pageshow', { persisted: true })));
    };
    rpc.mockResolvedValueOnce({ data: read(first) });
    await render(builder);
    await click('Revise concept');
    await importFile('My local draft');
    await foreground(second);
    expect(host.querySelector('textarea')?.value).toBe('My local draft');
    expect(button('Publish working concept').disabled).toBe(true);
    await click('Keep my draft and use the current revision as its base');
    expect(button('Publish working concept').disabled).toBe(false);
    rpc.mockResolvedValueOnce({ data: third.id }).mockResolvedValueOnce({ data: read(third) });
    await click('Publish working concept');
    expect(rpc).toHaveBeenCalledWith('publish_vehicle_working_concept', expect.objectContaining({ p_expected_revision: 'B', p_brief: 'My local draft' }));
    await click('Withdraw concept');
    await foreground({ ...third, id: 'D' });
    expect(host.textContent).not.toContain('Confirm withdrawal');
    expect(button('Withdraw concept')).toBeDefined();
    expect(rpc.mock.calls.filter(([name]) => name === 'publish_vehicle_working_concept')).toHaveLength(1);
  });

  it('withholds an old revision permalink and offers sign-in back to the exact truck', async () => {
    rpc.mockResolvedValueOnce({ data: { ...initial, can_publish: false } });
    await render(undefined, '#working-concept-withdrawn');
    expect(host.textContent).toContain('This revision is no longer public.');
    expect(decodeURIComponent(host.querySelector('a')!.getAttribute('href')!)).toBe('/login?returnUrl=/vehicle/' + car + '#working-concepts');
  });

  it('keeps wrong-vehicle imports out of this editor and out of Postgres', async () => {
    rpc.mockResolvedValueOnce({ data: initial });
    await render(builder);
    await click('Publish a concept');
    await importFile('# Another project\n[Vehicle profile](https://nuke.ag/vehicle/11111111-1111-4111-a111-111111111112)');
    expect(host.querySelector('[role="alert"]')?.textContent).toContain('different vehicle');
    expect(host.querySelector('textarea')?.value).toBe('');
    expect(rpc).toHaveBeenCalledTimes(1);
  });
});

it('imports a field note as an editable draft and keeps the original citation targets for another reader', async () => {
  const links = [
    { label: 'Original listing', href: 'https://bringatrailer.com/listing/2011-land-rover-range-rover-27' },
    { label: 'Replay bids', href: 'https://nuke.ag/?tab=archive&lot=' + car },
  ];
  const title = 'Paint & trim [red] *body* _cab_ \\ ' + '&'.repeat(110);
  const body = workingBrief(title, 'Compare [a photo](https://other.invalid) before ordering.\n\n    Check the trim.\n\n\tKeep the finish.', [{
    publicSource: true, title: 'Reference car', label: 'Bring a Trailer', saved: '2022-03-31', links,
  }])!;
  rpc.mockResolvedValueOnce({ data: initial });
  await render(builder);
  await click('Publish a concept');
  await importFile(body);
  expect(host.querySelector<HTMLInputElement>('input:not([type=file])')?.value).toBe(title);
  expect(host.querySelector('textarea')?.value).toBe(body);
  expect(rpc).toHaveBeenCalledTimes(1);
  const proposal = { id: 'public', title, brief: body, published_at: '2026-12-17T10:00:00Z' };
  rpc.mockResolvedValueOnce({ data: { can_publish: false, own_head: null, proposals: [proposal] } });
  await render();
  expect([...host.querySelectorAll<HTMLAnchorElement>('.vehicle-working-concept-text a')].map(a => a.href)).toEqual(links.map(a => a.href));
  expect(host.querySelector('.vehicle-working-concept-text h1, .vehicle-working-concept-text pre')).toBeNull();
  expect(host.querySelector('.vehicle-working-concept-text')?.textContent).toContain('Check the trim.');
  expect(host.querySelector('article h3 a')?.textContent).toBe(title);
  expect(host.querySelector('form')).toBeNull();
});
