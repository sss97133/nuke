// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot } from 'react-dom/client';
import { expect, it, vi } from 'vitest';
const fixture = vi.hoisted(() => ({ rpc: vi.fn() }));
vi.mock('../../lib/supabase', () => ({ supabase: { rpc: fixture.rpc } }));
import ProfileIdentity, { modelIdentityArtwork, presentationIdentityArtwork } from './ProfileIdentity';
const id = '10000000-0000-4000-8000-000000000001', other = '10000000-0000-4000-8000-000000000002';
const path = '/stacks/makes/emblems/k5-blazer-reference-pair-924a1de7d4cb.svg';
function response(vehicleId = id) {
  return { vehicle_id: vehicleId, marks: [{ identity_mark_id: 'mark', kind: 'model_wordmark', label: 'K5 Blazer', assets: [
    { id: 'source', identity_mark_id: 'mark', asset_kind: 'source', review_state: 'usable' },
    { id: 'vector', identity_mark_id: 'mark', source_asset_id: 'source', asset_kind: 'vector', review_state: 'usable',
      applicability_evidence: 'OER *157532 catalogue:1975–80 Chevrolet K5 Blazer', asset_path: path, width: 800, height: 325,
      source_context: 'Traced OER reproduction artwork, not evidence of actual installation.' },
  ] }] };
}
const identity = { make: 'Pontiac', model: 'Firebird', year: 1973 };
const makeId = '70000000-0000-4000-8000-000000000001';
function managedResponse() {
  const sha = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=';
  const original = { id: '20000000-0000-4000-8000-000000000001', asset_kind: 'source', review_state: 'reference' };
  const roles = (['year','make','model'] as const).map((role, index) => {
    const binding = `30000000-0000-4000-8000-00000000000${index+1}`;
    const reference = `50000000-0000-4000-8000-00000000000${index+1}`;
    const label = role === 'year' ? '1973' : role === 'make' ? 'PONTIAC' : 'Firebird';
    return { role, status: 'selected', eligible_bindings: 1, binding_ids: [binding], selected: {
      binding_id: binding, label,
      basis: { kind: 'catalogue_reference', note: 'Synthetic presentation witness, not factory identity.',reference_id:reference,source_asset_id:original.id }, original,
      catalogue: { id:reference,canonical_make_id:makeId,source_asset_id:original.id,reference_state:'reference',public_reference:true,vetted:false,
        mark_kind:role==='year'?'year_wordmark':role==='make'?'marque_emblem':'model_wordmark',brand:'Pontiac',family:'Firebird',
        year_start:role==='year'?1973:1970,year_end:role==='year'?1973:1981,display_label:label },
      asset: { id: `40000000-0000-4000-8000-00000000000${index+1}`, source_asset_id: original.id,
        identity_mark_id:reference,
        asset_kind: 'raster', review_state: 'usable', mime_type: 'image/png', sha256_base64: sha,
        asset_path: `/stacks/makes/emblems/synthetic-${role}.png`, width: 200, height: 80,
        source_context: 'Synthetic retained source.', method_parameters: { presentation: { tone: 'color', cap_height: 0.95, baseline: 0.02 } } },
    } };
  });
  return { vehicle_id: id, marks: [], presentation: { version: 1, managed: true, identity_snapshot: {...identity,canonical_make_id:makeId}, roles } };
}
it('uses exact current database roles and withholds malformed or conflicting selections', () => {
  expect(Object.keys(presentationIdentityArtwork(managedResponse(),id,identity)!.artwork)).toEqual(['year','make','model']);
  expect(presentationIdentityArtwork(managedResponse(),other,identity)).toBeNull();
  expect(presentationIdentityArtwork(managedResponse(),id,{...identity,year:1974})?.artwork).toEqual({});
  expect(presentationIdentityArtwork(managedResponse(),id,{...identity,model:'Trans Am'})?.artwork).toEqual({});
  for (const change of [
    (r: any) => { r.presentation.roles[2].status='conflict'; },
    (r: any) => { r.presentation.roles[2].eligible_bindings=2; },
    (r: any) => { r.presentation.roles.push(r.presentation.roles[2]); },
    (r: any) => { r.presentation.roles[2].selected.label='Super Duty'; },
    (r: any) => { r.presentation.roles[2].selected.original.review_state='withdrawn'; },
    (r: any) => { r.presentation.roles[2].selected.asset.asset_path='https://unrelated.test/art.png'; },
    (r: any) => { r.presentation.roles[2].selected.asset.asset_path='/stacks/makes/../private.png'; },
    (r: any) => { r.presentation.roles[2].selected.asset.sha256_base64='missing'; },
    (r: any) => { r.presentation.roles[2].selected.asset.width=0; },
    (r: any) => { r.presentation.roles[2].selected.asset.method_parameters.presentation.cap_height=0; },
    (r: any) => { r.presentation.roles[2].binding_ids=[]; },
    (r: any) => { r.presentation.roles[2].selected.catalogue.mark_kind='marque_emblem'; },
    (r: any) => { r.presentation.roles[2].selected.catalogue.source_asset_id=other; },
    (r: any) => { r.presentation.roles[2].selected.catalogue.vetted=true; },
    (r: any) => { r.presentation.roles[2].selected.catalogue.public_reference=false; },
    (r: any) => { r.presentation.roles[2].selected.catalogue.canonical_make_id=other; },
    (r: any) => { r.presentation.roles[2].selected.catalogue.family='GTO'; },
    (r: any) => { r.presentation.roles[2].selected.catalogue.year_start=1974; },
  ]) {
    const value=managedResponse(); change(value);
    const selected=presentationIdentityArtwork(value,id,identity)!;
    expect(selected.managed).toBe(true);
    expect(selected.artwork.model).toBeUndefined();
  }
});
it('renders database revisions with working identity controls and does not reopen local artwork after withdrawal', async () => {
  (globalThis as typeof globalThis & { IS_REACT_ACT_ENVIRONMENT: boolean }).IS_REACT_ACT_ENVIRONMENT = true;
  const host=document.createElement('div'),root=createRoot(host),explore=vi.fn();
  fixture.rpc.mockResolvedValue({ data:managedResponse(),error:null });
  try {
    await act(async () => root.render(<ProfileIdentity vehicleId={id} {...identity} compact onExplore={explore} />));
    expect(host.querySelectorAll('[data-artwork-revision]')).toHaveLength(3);
    expect([...host.querySelectorAll('img')].every(img => img.src.includes('synthetic-') && img.src.includes('?revision='))).toBe(true);
    await act(async () => (host.querySelector('[aria-label="Explore Pontiac in this profile"]') as HTMLButtonElement).click());
    expect(explore).toHaveBeenCalledWith('make','Pontiac');
    await act(async () => host.querySelector('[data-role="model"] img')!.dispatchEvent(new Event('error')));
    expect(host.querySelectorAll('img')).toHaveLength(2);
    expect(host.querySelector('.vehicle-identity__model')?.textContent).toBe('Firebird');
    const withdrawn=managedResponse();
    for (const role of withdrawn.presentation.roles) { role.status='missing'; role.eligible_bindings=0; }
    fixture.rpc.mockResolvedValue({ data:withdrawn,error:null });
    await act(async () => window.dispatchEvent(new Event('focus')));
    expect(host.querySelectorAll('img')).toHaveLength(0);
    expect(host.querySelectorAll('[data-artwork-revision]')).toHaveLength(0);
    expect(host.textContent).toContain('Firebird');
    expect(host.querySelector('[aria-label="Explore Firebird in this profile"]')).not.toBeNull();
  } finally { await act(async () => root.unmount()); }
});
it('rejects a late same-vehicle response after a newer withdrawal read', async () => {
  (globalThis as typeof globalThis & { IS_REACT_ACT_ENVIRONMENT: boolean }).IS_REACT_ACT_ENVIRONMENT = true;
  const host=document.createElement('div'),root=createRoot(host);
  let resolveOld: (value: unknown) => void;
  fixture.rpc.mockImplementationOnce(() => new Promise(resolve => { resolveOld=resolve; }));
  try {
    await act(async () => root.render(<ProfileIdentity vehicleId={id} {...identity} compact />));
    const withdrawn=managedResponse();
    for (const role of withdrawn.presentation.roles) { role.status='missing'; role.eligible_bindings=0; }
    fixture.rpc.mockResolvedValue({ data:withdrawn,error:null });
    await act(async () => window.dispatchEvent(new Event('focus')));
    expect(host.querySelectorAll('img')).toHaveLength(0);
    await act(async () => resolveOld!({ data:managedResponse(),error:null }));
    expect(host.querySelectorAll('img')).toHaveLength(0);
    expect(host.textContent).toContain('Firebird');
  } finally { await act(async () => root.unmount()); }
});
it('requires the exact vehicle/model, original-backed usable vector and qualified local path', () => {
  expect(modelIdentityArtwork(response(), id, 'K5 Blazer')?.path).toBe(path);
  expect(modelIdentityArtwork(response(), other, 'K5 Blazer')).toBeNull();
  expect(modelIdentityArtwork(response(), id, 'C10')).toBeNull();
  for (const change of [(r: any) => { r.marks[0].assets[0].review_state = 'withdrawn'; },
    (r: any) => { r.marks[0].assets[1].review_state = 'draft'; },
    (r: any) => { r.marks[0].assets[1].asset_path = 'https://evil.test/art.svg'; },
    (r: any) => { r.marks[0].assets[1].applicability_evidence = ''; },
    (r: any) => { r.marks.push(r.marks[0]); }]) {
    const r = response(); change(r); expect(modelIdentityArtwork(r, id, 'K5 Blazer')).toBeNull();
  }
});
it('replaces the model once, keeps exploration and text on image failure, and rejects a late prior-vehicle response', async () => {
  (globalThis as typeof globalThis & { IS_REACT_ACT_ENVIRONMENT: boolean }).IS_REACT_ACT_ENVIRONMENT = true;
  const host = document.createElement('div'), root = createRoot(host), explore = vi.fn();
  let resolveFirst: (value: any) => void;
  fixture.rpc.mockImplementationOnce(() => new Promise(resolve => { resolveFirst = resolve; }));
  const render = (vehicleId: string) => root.render(<ProfileIdentity vehicleId={vehicleId} make="Chevrolet" model="K5 Blazer" year={1977} compact onExplore={explore} />);
  try {
    await act(async () => render(id));
    expect(host.querySelector('img')).toBeNull();
    fixture.rpc.mockResolvedValue({ data: response(other), error: null });
    await act(async () => render(other));
    expect(host.querySelector('img')?.getAttribute('src')).toBe(path);
    await act(async () => resolveFirst!({ data: { ...response(), marks: [] }, error: null }));
    expect(host.querySelector('img')?.getAttribute('src')).toBe(path);
    expect(host.querySelectorAll('button[aria-label="Explore K5 Blazer in this profile"]')).toHaveLength(1);
    await act(async () => (host.querySelector('button[aria-label="Explore K5 Blazer in this profile"]') as HTMLButtonElement).click());
    expect(explore).toHaveBeenCalledWith('model', 'K5 Blazer');
    await act(async () => host.querySelector('img')!.dispatchEvent(new Event('error')));
    expect(host.querySelector('img')).toBeNull();
    expect(host.querySelector('.vehicle-identity__model')?.textContent).toBe('K5 Blazer');
  } finally { await act(async () => root.unmount()); }
});
it('empty or failed catalogue reads keep readable identity', async () => {
  (globalThis as typeof globalThis & { IS_REACT_ACT_ENVIRONMENT: boolean }).IS_REACT_ACT_ENVIRONMENT = true;
  const host = document.createElement('div'), root = createRoot(host);
  try {
    fixture.rpc.mockResolvedValueOnce({ data: { vehicle_id: id, marks: [] }, error: null });
    await act(async () => root.render(<ProfileIdentity vehicleId={id} make="Chevrolet" model="K5 Blazer" year={1977} compact />));
    expect(host.querySelector('.vehicle-identity__model')?.textContent).toBe('K5 Blazer');
    fixture.rpc.mockRejectedValueOnce(Error('unavailable'));
    await act(async () => root.render(<ProfileIdentity vehicleId={other} make="Chevrolet" model="K5 Blazer" year={1977} compact />));
    expect(host.querySelector('.vehicle-identity__model')?.textContent).toBe('K5 Blazer');
    expect(host.querySelector('img')).toBeNull();
  } finally { await act(async () => root.unmount()); }
});
it('reads artwork once while the tab stays open, and retries on the clock only after a failure', async () => {
  (globalThis as typeof globalThis & { IS_REACT_ACT_ENVIRONMENT: boolean }).IS_REACT_ACT_ENVIRONMENT = true;
  vi.useFakeTimers();
  const host = document.createElement('div'), root = createRoot(host);
  const minutes = async (n: number) => { await act(async () => { await vi.advanceTimersByTimeAsync(n * 60_000); }); };
  try {
    fixture.rpc.mockReset();
    fixture.rpc.mockResolvedValueOnce({ data: null, error: { message: 'down' } }).mockRejectedValueOnce(Error('down'));
    fixture.rpc.mockResolvedValue({ data: managedResponse(), error: null });
    await act(async () => root.render(<ProfileIdentity vehicleId={id} {...identity} compact />));
    expect(host.querySelectorAll('img')).toHaveLength(0);
    await minutes(2);
    expect(host.querySelectorAll('img')).toHaveLength(3);
    expect(fixture.rpc).toHaveBeenCalledTimes(3);
    await minutes(10);
    expect(fixture.rpc).toHaveBeenCalledTimes(3);
    await act(async () => window.dispatchEvent(new Event('focus')));
    expect(fixture.rpc).toHaveBeenCalledTimes(4);
  } finally { await act(async () => root.unmount()); vi.useRealTimers(); }
});
