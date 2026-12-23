// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot } from 'react-dom/client';
import { renderToStaticMarkup } from 'react-dom/server';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import type { FieldEvidenceGroup } from './hooks/useFieldEvidence';

const fixture = vi.hoisted(() => ({ provenance: {} as any, inventory: {} as any, claims: {} as any }));
vi.mock('./hooks/useFieldEvidence', () => ({ useFieldEvidence: () => fixture.claims }));
vi.mock('./hooks/useFieldProvenance', async importOriginal => ({
  ...await importOriginal<typeof import('./hooks/useFieldProvenance')>(), useFieldProvenance: () => fixture.provenance,
}));
vi.mock('./hooks/useVehicleImageEvidence', async importOriginal => ({
  ...await importOriginal<typeof import('./hooks/useVehicleImageEvidence')>(),
  useVehicleImageEvidence: () => fixture.inventory,
}));
vi.mock('../../components/PrefetchLink', () => ({ default: ({ to, children }: any) => <a href={to}>{children}</a> }));
vi.mock('../../components/popups/usePopup', () => ({ usePopup: () => ({ closeTop: vi.fn() }) }));
import FieldEvidencePopup from './FieldEvidencePopup';
const render = (evidence?: FieldEvidenceGroup) => renderToStaticMarkup(<FieldEvidencePopup vehicleId="local-vehicle" field="vin" label="VIN" value="Unknown" evidence={evidence} />);

beforeEach(() => {
  fixture.claims = { evidence: {}, loading: false, error: null };
  fixture.inventory = { data: { images: [], complete: true }, isLoading: false, refetch: vi.fn() };
  fixture.provenance = { isLoading: false, error: null, data: { value: null, evidence: [], observations: [
    { id: 'local-observation', value: 'SOURCE-VIN', confidence: 0.6, source_url: 'https://example.com/listing', source_slug: 'listing-source', observed_at: '2026-10-03T12:00:00Z' },
  ] } };
});
it('opens one listing statement on a blank VIN and rechecks the vehicle and read scope', () => {
  const url = 'https://carsandbids.com/auctions/3xYp1AxQ/1972-example-coupe';
  const car = { id: 'local-vehicle', year: 1972, listing_kind: 'vehicle', is_public: true,
    vin: null, listing_url: url, discovery_url: url } as import('./types').Vehicle;
  const data = fixture.provenance.data = { field: 'vin', vehicle_id: car.id, value: null, evidence: [], observations: [],
    coverage: { contract: 'field_provenance_aggregate_cap_v1', status: 'complete_current_reader' },
    identifier_consensus: { kind: 'vin', method: 'identifier_consensus_v1', status: 'weak', canonical_value: null,
      shared_with_vehicles: 1, values: [{ value: 'CZ572081', value_norm: 'CZ572081', citations: 1, independent_sources: 1,
        images: 0, evidence_mix: { listing_text: 1 }, text_sources: ['carsandbids'], current_chassis_listing: url, rule_flags: ['no_rule'] }] } };
  const show = (value = '') => renderToStaticMarkup(<FieldEvidencePopup vehicleId={car.id} field="vin" label="VIN"
    value={value} listingSubject={car} presentation="citations" />);
  const html = show();
  expect(html).toContain('CZ572081');
  expect(html).toContain('Same number on 1 other record');
  expect(html).toContain(url);
  expect(html).not.toContain('no supporting citation');
  expect(show('existing')).not.toContain('CZ572081');
  data.vehicle_id = 'stale';
  expect(show()).not.toContain('CZ572081');
  fixture.provenance.data = { ...data, vehicle_id: car.id, withheld: true };
  expect(show()).not.toContain('CZ572081');
});

it('opens a cited object and quotation immediately without claim drawers or scores', () => {
  fixture.inventory.data.images = [{ id: 'cited-image', image_url: 'https://example.test/physical.jpg' }];
  const row = { id: 'reading', source_image_id: 'cited-image', field_value: 'Stamped text', source_type: 'ai_visual',
    extraction_context: 'photo-pipeline landing v1: text on the physical plate' };
  fixture.claims.evidence.vin = { sources: [row, { ...row, id: 'copy', source_type: 'system_update' }] };
  const html = renderToStaticMarkup(<FieldEvidencePopup vehicleId="local-vehicle" field="vin" label="VIN" value="Stored value" presentation="citations" />);
  expect(html).toContain('https://example.test/physical.jpg');
  expect(html).toContain('text on the physical plate');
  expect(html).not.toContain('<details');
  expect(html).not.toContain('CLAIM RECORDS');
  expect(html).not.toContain('Stored score');
  expect(html).not.toContain('system update');
});
it('keeps examined and conflict-side facet photos out of an unlabelled current-value citation figure', () => {
  fixture.provenance.data.observations = [];
  const direct = { imageId: 'direct-image', facet: 'current', status: 'reading', relation: 'source' };
  const examined = { imageId: 'examined-image', facet: 'current', status: 'missing', relation: 'examined' };
  const conflict = { imageId: 'conflict-image', facet: 'current', status: 'conflict', relation: 'conflict_side' };
  fixture.inventory.data.citations = [direct, examined, conflict];
  fixture.inventory.data.citedImages = [
    { image: { id: 'direct-image', image_url: 'https://example.test/direct.jpg' }, citations: [direct] },
    { image: { id: 'examined-image', image_url: 'https://example.test/examined.jpg' }, citations: [examined] },
    { image: { id: 'conflict-image', image_url: 'https://example.test/conflict.jpg' }, citations: [conflict] },
  ];
  const html = renderToStaticMarkup(<FieldEvidencePopup vehicleId="local-vehicle" field="engine_type" label="Engine" value="V8" presentation="citations" />);
  expect(html).toContain('direct.jpg');
  expect(html).not.toContain('examined.jpg');
  expect(html).not.toContain('conflict.jpg');
  expect(html).not.toContain('engine.current');
});
it('opens an appearance witness directly but never attaches its reading to replacement bytes', () => {
  fixture.provenance.data.observations = [];
  fixture.provenance.data.image_observations = [{ observation_id: 'appearance-reading', image_id: 'appearance-image',
    image_url: 'https://example.test/reviewed.jpg', source_url: 'https://example.test/reviewed.jpg',
    value: 'Sport-style', image_region: { label: 'Visible exterior treatment' },
    limitation: 'Factory trim is not established by this photograph.' }];
  fixture.inventory.data.images = [{ id: 'appearance-image', image_url: 'https://example.test/reviewed.jpg' }];
  const view = () => renderToStaticMarkup(<FieldEvidencePopup vehicleId="local-vehicle" field="appearance" label="Appearance" value="Sport-style" presentation="citations" />);
  const current = view();
  expect(current).toContain('reviewed.jpg'); expect(current).toContain('Visible exterior treatment');
  expect(current).not.toContain('<details'); expect(current).not.toContain('CLAIM RECORDS');
  fixture.inventory.data.images[0].image_url = 'https://example.test/replacement.jpg';
  fixture.provenance.data.image_observations[0].image_url = 'https://example.test/replacement.jpg';
  const replaced = view();
  expect(replaced).not.toContain('<img'); expect(replaced).not.toContain('Visible exterior treatment');
  expect(replaced).toContain('Current image citation unavailable');
  expect(replaced).toContain('/vehicle/local-vehicle/observation/appearance-reading');
  fixture.inventory.isLoading = true;
  expect(view()).toContain('Reading sources');
  expect(view()).not.toContain('Current image citation unavailable');
});
it('keeps facet-only conflict and examined photographs inspectable in the default drill', () => {
  fixture.provenance.data.observations = [];
  const conflict = { imageId: 'conflict-image', itemKey: 'engine.current.family', facet: 'current', status: 'conflict', relation: 'conflict_side', sideValue: 'V6', source: {} };
  const examined = { imageId: 'examined-image', itemKey: 'engine.current.code', facet: 'current', status: 'missing', relation: 'examined', source: {} };
  fixture.inventory.data.citations = [conflict, examined];
  fixture.inventory.data.citedImages = [
    { image: { id: 'conflict-image', image_url: 'https://example.test/conflict.jpg' }, citations: [conflict] },
    { image: { id: 'examined-image', image_url: 'https://example.test/examined.jpg' }, citations: [examined] },
  ];
  const html = renderToStaticMarkup(<FieldEvidencePopup vehicleId="local-vehicle" field="engine_type" label="Engine" value="V8" />);
  expect(html).toContain('conflict.jpg'); expect(html).toContain('examined.jpg');
  expect(html).toContain('Conflicting report'); expect(html).toContain('V6');
  expect(html).toContain('Examined source'); expect(html).not.toContain('engine.current.family');
});
it('preserves denied and refused source responses in the citation presentation', () => {
  fixture.claims.evidence.vin = { sources: [{ id: 'retained-claim', field_value: 'WITHHELD-CLAIM', source_type: 'manual_review', source_image_id: 'retained-image' }] };
  fixture.inventory.data.images = [{ id: 'retained-image', image_url: 'https://example.test/withheld.jpg' }];
  fixture.provenance.data = null;
  const citations = () => renderToStaticMarkup(<FieldEvidencePopup vehicleId="local-private" field="vin" label="VIN" value="WITHHELD-VALUE" presentation="citations" />);
  expect(citations()).toContain('unavailable or this record is private');
  expect(citations()).not.toContain('WITHHELD');
  expect(citations()).not.toContain('withheld.jpg');
  fixture.provenance.data = { coverage: { status: 'refused_input_limit' } };
  expect(citations()).toContain('Coverage is unknown');
  expect(citations()).not.toContain('WITHHELD');
  expect(citations()).not.toContain('withheld.jpg');
});
it('retries a failed claims reader from the citation presentation', async () => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
  const claimsRetry = vi.fn(), sourceRetry = vi.fn(), imageRetry = vi.fn();
  fixture.claims.error = new Error('claim read failed'); fixture.claims.refetch = claimsRetry;
  fixture.provenance.refetch = sourceRetry; fixture.inventory.refetch = imageRetry;
  const host = document.createElement('div'); document.body.append(host); const root = createRoot(host);
  await act(async () => root.render(<FieldEvidencePopup vehicleId="local-vehicle" field="vin" label="VIN" value="Unknown" presentation="citations" />));
  const retry = [...host.querySelectorAll('button')].find(button => button.textContent === 'Retry sources')!;
  await act(async () => retry.click());
  expect(claimsRetry).toHaveBeenCalledOnce();
  expect(sourceRetry).not.toHaveBeenCalled(); expect(imageRetry).not.toHaveBeenCalled();
  await act(async () => root.unmount()); host.remove();
});
describe('canonical value -> attributed observation', () => {
  it('makes a retained claim and its correction history reachable even without a parent-supplied group', () => {
    const row = { id: 'local-claim', vehicle_id: 'local-vehicle', field_name: 'vin', field_value: 'SOURCE-VIN',
      source_type: 'manual_review', source_confidence: 80, confidence: .8, status: 'accepted',
      extraction_context: 'Exact retained account', created_at: '2026-01-01T00:00:00Z',
      source_image_id: '00000000-0000-4000-8000-000000000002' };
    fixture.claims.evidence.vin = { primary: row, sources: [row], totalSources: 1, agreementCount: 1, hasConflict: false,
      history: [{ ...row, id: 'withdrawn-claim', status: 'superseded', field_value: 'WITHDRAWN-VIN', extraction_context: 'Wrong source interpretation' }] };
    const html = render();
    expect(html).toContain('Exact retained account');
    expect(html).toContain('Recorded decision: accepted');
    expect(html).toContain('Correction history');
    expect(html).toContain('WITHDRAWN-VIN');
    expect(html).toContain('Wrong source interpretation');
    expect(html).toContain('/vehicle/local-vehicle/image/00000000-0000-4000-8000-000000000002');
    expect(html).toContain('IMAGE CITATION OUTSIDE CURRENT GALLERY');
    expect(html).not.toContain('No image citation is recorded');
    expect(html).toContain('RECORDED VEHICLE VALUE');
  });
  it('shows the qualified engine winner with its unit and identifies its report', () => {
    fixture.provenance.data.canonical = { status: 'resolved', value: '2.5', observation_id: 'local-observation' };
    fixture.provenance.data.observations[0].value = '2.5';
    const html = renderToStaticMarkup(<FieldEvidencePopup vehicleId="local-vehicle" field="engine_displacement_l" label="DISPLACEMENT" value="2.5 L" />);
    expect(html).toContain('RESOLVED SOURCE CLAIM'); expect(html).toContain('<strong>2.5 L</strong>');
    expect(html).toContain('RESOLVED REPORT'); expect(html).toContain('does not establish factory or current physical configuration');
  });
  it('keeps reports available when the engine winner cannot be read', () => {
    fixture.provenance.data.canonical = { status: 'unavailable' };
    const html = renderToStaticMarkup(<FieldEvidencePopup vehicleId="local-vehicle" field="engine_configuration" label="ENGINE CONFIGURATION" value="Unknown" />);
    expect(html).toContain('resolved value could not be read'); expect(html).toContain('SOURCE-VIN');
    expect(html).not.toContain('RESOLVED REPORT'); expect(html).not.toContain('canonical value is unknown');
  });
  it('keeps canonical unknown separate from a real report and links the observation and source', () => {
    const html = render();
    expect(html).toContain('The canonical value is unknown'); expect(html).toContain('SOURCE-VIN');
    expect(html).toContain('href="/vehicle/local-vehicle/observation/local-observation"');
    expect(html).toContain('href="https://example.com/listing"');
    expect(html).toContain('Ingest time: Unavailable'); expect(html).toContain('Method: Unavailable');
    expect(html).toContain('Model self-score (not corroboration): 0.6');
  });
  it('does not hide a report with no usable link or turn repeated reports into independent support', () => {
    fixture.provenance.data.observations[0].source_url = 'javascript:alert(1)';
    fixture.provenance.data.observations.push({ ...fixture.provenance.data.observations[0], id: 'local-repeat' });
    const html = render(); expect(html).toContain('Link unavailable'); expect(html).not.toContain('javascript:');
    expect(html).toContain('local-repeat'); expect(html).not.toContain('independent confirmations');
    fixture.provenance.data.observations[0].source_url = null;
    expect(render()).toContain('Inspect observation local-observation');
  });
  it('shows repeated captures of one listing claim once, keeping every capture reachable', () => {
    // Live 2026-10-15: one displacement claim drilled to 16 identical rows from 16 captures of one page.
    const base = { ...fixture.provenance.data.observations[0], source_value: 'Synthetic quotation.', extraction_method: 'retained_listing_property_projection_v1' };
    fixture.provenance.data.observations = Array.from({ length: 16 }, (_, n) => ({ ...base, id: `local-capture-${n}`, observed_at: `2026-10-${String(n + 1).padStart(2, '0')}T12:00:00Z` }));
    fixture.provenance.data.observations.push({ ...base, id: 'local-other-quote', source_value: 'Another synthetic quotation.' },
      { ...base, id: 'local-other-value', value: 'OTHER-VIN' }, { ...base, id: 'local-other-page', source_url: 'https://example.com/relisting' });
    const html = render();
    expect(html.match(/SOURCE REPORT · /g)?.length).toBe(4);
    expect(html).toContain('16 records from this page');
    expect(html).toContain('repeat one source claim');
    for (let n = 0; n < 16; n++) expect(html).toContain(`Inspect observation local-capture-${n}`);
    for (const id of ['local-other-quote', 'local-other-value', 'local-other-page']) expect(html).toContain(`Inspect observation ${id}`);
  });
  it('lets the resolved report represent its repeated captures', () => {
    const base = { ...fixture.provenance.data.observations[0], value: '2.5', source_value: 'Synthetic quotation.' };
    fixture.provenance.data.observations = [{ ...base, id: 'local-first' }, { ...base, id: 'local-resolved' }];
    fixture.provenance.data.canonical = { status: 'resolved', value: '2.5', observation_id: 'local-resolved' };
    const html = renderToStaticMarkup(<FieldEvidencePopup vehicleId="local-vehicle" field="engine_displacement_l" label="DISPLACEMENT" value="2.5 L" />);
    expect(html.indexOf('Inspect observation local-resolved')).toBeLessThan(html.indexOf('RESOLVED REPORT'));
    expect(html.indexOf('RESOLVED REPORT')).toBeLessThan(html.indexOf('Inspect observation local-first'));
    expect(html).toContain('2 records from this page');
  });
  it('preserves optional deployed clocks and method without deriving a resolution', () => {
    Object.assign(fixture.provenance.data.observations[0], { ingested_at: '2026-10-03T13:00:00Z', extraction_method: 'structured_import' });
    const group = { sources: [], hasConflict: true, conflictType: 'genuine' } as unknown as FieldEvidenceGroup;
    const html = render(group);
    expect(html).toContain('Source claims differ'); expect(html).toContain('No resolution is established');
    expect(html).toContain('structured_import'); expect(html).not.toContain('Ingest time: Unavailable');
  });
  it('lets readers open a retained excerpt and its original record with distinct source clocks and unknowns', () => {
    Object.assign(fixture.provenance.data.observations[0], {
      content: 'Retained source claim: This 1995 example was reported by its seller.',
      source_observation_id: '00000000-0000-4000-8000-000000000001',
      source_observed_at: '2026-10-01T12:00:00Z', source_recorded_at: '2026-10-01T12:01:00Z',
      independent_source: false, source_event_time_status: 'unknown', identity_resolution_status: 'unverified',
      factory_configuration_status: 'unknown', current_configuration_status: 'unknown',
    });
    const html = render();
    expect(html).toContain('<details><summary>Read retained evidence</summary>');
    expect(html).toContain('Retained source claim: This 1995 example');
    expect(html).toContain('OBSERVATION EXCERPT · UP TO 400 CHARACTERS');
    expect(html).toContain('/vehicle/local-vehicle/observation/00000000-0000-4000-8000-000000000001');
    expect(html).toContain('Source observation time: 2026-10-01T12:00:00Z');
    expect(html).toContain('Source record time: 2026-10-01T12:01:00Z');
    expect(html).toContain('Source event time: Unknown');
    expect(html).toContain('not an independent confirmation');
    expect(html).toContain('This report leaves vehicle identity unverified');
    expect(html).toContain('Factory and current configuration are unknown in this report');
  });
  it('escapes retained text and refuses malformed source-record routes without inventing clocks', () => {
    Object.assign(fixture.provenance.data.observations[0], {
      content: '<script>untrusted source text</script>', source_observation_id: '../../another-vehicle',
      independent_source: true,
    });
    const html = render();
    expect(html).toContain('&lt;script&gt;untrusted source text&lt;/script&gt;');
    expect(html).not.toContain('<script>'); expect(html).not.toContain('another-vehicle');
    expect(html).toContain('Source observation time: Unknown');
    expect(html).toContain('Source record time: Unknown');
    expect(html).not.toContain('independent confirmation');
  });
  it('does not add an empty evidence detail to older reader responses', () => {
    expect(render()).not.toContain('Read retained evidence');
  });
  it('qualifies multiple claims when opened before the parent evidence group arrives', () => {
    fixture.provenance.data.value = '4x4';
    fixture.provenance.data.evidence = [
      { source: 'nhtsa', source_type: 'vin_decode', value: '4x2' },
      { source: 'bat', source_type: 'bat', value: '4x4' },
    ];
    const html = render();
    expect(html).toContain('4x2'); expect(html).toContain('4x4');
    expect(html).toContain('This display does not establish whether differences have been resolved');
    expect(html).not.toContain('Source claims differ.');
  });
  it('renders denial without leaking a supplied value or treating failure as absence', () => {
    fixture.provenance.data = null;
    const html = renderToStaticMarkup(<FieldEvidencePopup vehicleId="local-private" field="vin" label="VIN" value="DO-NOT-EXPOSE" />);
    expect(html).toContain('unavailable or this record is private'); expect(html).not.toContain('DO-NOT-EXPOSE');
    fixture.provenance.error = new Error('local simulated failure');
    expect(render()).toContain('could not be read. Its absence has not been established');
  });
  it('renders refused coverage without treating withheld arrays as empty evidence', () => {
    fixture.provenance.data.coverage = { status: 'refused_input_limit' };
    const html = render({ sources: [{ source_type: 'bat', field_value: 'SUPPLIED-CLAIM' }] } as unknown as FieldEvidenceGroup);
    expect(html).toContain('Source evidence could not be loaded completely');
    expect(html).toContain('Coverage is unknown');
    expect(html).not.toContain('SOURCE-VIN');
    expect(html).not.toContain('SUPPLIED-CLAIM');
    expect(html).not.toContain('canonical value is unknown');
  });
});


it('does not turn pending source or image reads into missing evidence', () => {
  fixture.provenance = { isLoading: true, data: undefined };
  let html = render();
  expect(html).toContain('Reading source evidence');
  expect(html).not.toContain('No source claim was returned');
  expect(html).not.toContain('IMAGE CITATION MISSING');
  fixture.provenance = { isLoading: false, data: { value: null, evidence: [], observations: [] } };
  fixture.inventory = { isLoading: true, data: undefined };
  html = render();
  expect(html).toContain('Reading image evidence');
  expect(html).not.toContain('IMAGE CITATION MISSING');
});
it('identifies which reader failed, retains attributed reports, and offers its retry', () => {
  fixture.inventory.error = new Error('image reader unavailable');
  let html = render();
  expect(html).toContain('Image evidence could not be read');
  expect(html).toContain('Retry image evidence');
  expect(html).toContain('SOURCE-VIN');
  expect(html).not.toContain('IMAGE CITATION MISSING');
  expect(html).not.toContain('No source claim was returned');
  fixture.inventory.error = null;
  fixture.provenance.error = new Error('source reader unavailable');
  html = render();
  expect(html).toContain('Source evidence could not be read');
  expect(html).toContain('Retry source evidence');
  expect(html).not.toContain('Image evidence could not be read');
});


it('retries only the failed reader and disables its action while a retry is running', async () => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
  const sourceRetry = vi.fn(), imageRetry = vi.fn();
  fixture.provenance.refetch = sourceRetry;
  fixture.inventory.refetch = imageRetry;
  fixture.inventory.error = new Error('image read failed');
  const host = document.createElement('div'); document.body.append(host); const root = createRoot(host);
  const mount = () => act(async () => root.render(<FieldEvidencePopup vehicleId="local-vehicle" field="vin" label="VIN" value="Unknown" />));
  try {
    await mount();
    await act(async () => host.querySelector<HTMLButtonElement>('button')!.click());
    expect(imageRetry).toHaveBeenCalledOnce(); expect(sourceRetry).not.toHaveBeenCalled();
    fixture.inventory.isFetching = true;
    await mount();
    expect(host.querySelector<HTMLButtonElement>('button')!.disabled).toBe(true);
    fixture.inventory.error = null;
    fixture.provenance.error = new Error('source read failed');
    await mount();
    await act(async () => host.querySelector<HTMLButtonElement>('button')!.click());
    expect(sourceRetry).toHaveBeenCalledOnce();
    expect(imageRetry).toHaveBeenCalledOnce();
  } finally { await act(async () => root.unmount()); host.remove(); }
});
it('says a withheld field is private, in both presentations, and never reports missing evidence', () => {
  const withheld = { field: 'owner_name', value: null, withheld: true, withheld_reason: 'column_not_public', evidence: [], observations: [], image_observations: [],
    inline_source: null, source_image_url: null, current_correction: null, coverage: null };
  fixture.provenance = { isLoading: false, data: withheld };
  const citations = () => renderToStaticMarkup(<FieldEvidencePopup vehicleId="local-vehicle" field="owner_name" label="Owner" value="" presentation="citations" />);
  for (const html of [render(), citations()]) {
    expect(html).toContain('Private: only the owner and the people tied to this car can see this field.');
    expect(html).not.toContain('No source claim was returned');
    expect(html).not.toContain('IMAGE CITATION MISSING');
    expect(html).not.toContain('could not be loaded completely');
  }
  fixture.provenance = { isLoading: false, data: { ...withheld, field: null, withheld_reason: 'field_not_recognized' } };
  expect(render()).toContain('This record has no field by that name.');
});

it('shows the reported field, publisher and saved date from separate eBay listings', () => {
  const base = { value: 'Automatic 4-Speed', source_slug: 'ebay_motors', source_value: null, content: '@font-face { font-display: optional; }',
    ingested_at: '2026-12-03T10:45:48Z', source_url: 'https://www.ebay.com/itm/267862067471', id: 'first' };
  fixture.provenance.data.observations = [base, { ...base, id: 'repeat' },
    { ...base, id: 'second', source_url: 'https://www.ebay.com/itm/267855024964' }];
  const html = renderToStaticMarkup(<FieldEvidencePopup vehicleId="vehicle" field="transmission" label="Transmission" value="Automatic"
    presentation="citations" />);
  expect(html.match(/Automatic 4-Speed/g)).toHaveLength(2);
  expect(html).toContain('eBay Motors');
  expect(html).toContain('source-logos/ebay_motors.png');
  expect(html).toContain('2026-12-03T10:45:48Z');
  expect(html).toContain('2 records from this page');
  expect(html).toContain('https://www.ebay.com/itm/267855024964');
  expect(html).not.toContain('@font-face');
});

describe('multiple readings of a retained listing page', () => {
  const page = {
    id: 'listing', kind: 'listing', source_slug: 'barrett-jackson', source_url: 'https://barrett-jackson.com/test',
    ingested_at: '2026-10-30T10:00:00Z', observed_at: '2026-03-30T13:20:00Z',
    extraction_method: 'retained_native_fields_v1', source_capture_sha256: 'a'.repeat(64), value: 'White',
  };
  const earlier = { ...page, id: 'earlier', ingested_at: '2026-10-29T10:00:00Z' };
  const field = {
    id: 'field', kind: 'specification', source_slug: page.source_slug, source_url: page.source_url, value: 'White',
    source_observation_id: page.id, source_observed_at: page.observed_at, source_recorded_at: page.ingested_at,
    source_extraction_method: page.extraction_method, independent_source: false,
    extraction_method: 'retained_listing_property_projection_v1',
    observed_at: page.ingested_at, ingested_at: '2026-12-23T12:00:00Z',
  };
  const together = <T extends { id: string },>(rows: T[]) => rows.map(row => ({
    ...row, capture_group: { id: page.id, captured_at: page.observed_at, record_count: rows.length },
  }));
  const citations = (rows: unknown[]) => {
    fixture.provenance.data.observations = rows;
    return renderToStaticMarkup(<FieldEvidencePopup vehicleId="local-vehicle" field="interior_color" label="Interior color"
      value="White" presentation="citations" />);
  };
  it('dates the page once and exposes all saved records even when the derived reading arrives first', () => {
    const html = citations(together([field, earlier, page]));
    expect(html.match(/<article /g)).toHaveLength(1);
    expect(html).toContain('3 records from one capture');
    expect(html).toContain(`Captured <time dateTime="${page.observed_at}"`);
    expect(html).toContain('Field reading');
    expect(html.match(/>White</g)).toHaveLength(1);
    for (const row of [field, earlier, page]) {
      expect(html).toContain(`/observation/${row.id}"`);
      expect(html).toContain(`dateTime="${row.ingested_at}"`);
    }
  });
  it('avoids capture counts even for identical bytes and timestamps without a qualified group', () => {
    for (const change of [{}, { observed_at: '2026-04-02T10:30:00Z' }, { source_capture_sha256: 'b'.repeat(64) },
      { source_capture_sha256: null }, { source_capture_sha256: 'bad' }, { observed_at: null }]) {
      const html = citations([page, { ...earlier, ...change }]);
      expect(html).toContain('2 records from this page');
      expect(html).not.toContain('from one capture');
      expect(html).not.toContain('Captured <time');
    }
  });
  it('does not infer a shared capture from matching reading metadata or collapse separate qualified groups', () => {
    expect(citations([page, field]).match(/<article /g)).toHaveLength(2);
    const group = together([page, field]);
    const next = together([earlier, { ...field, id: 'later' }]).map(row => ({
      ...row, capture_group: { ...row.capture_group, id: earlier.id, captured_at: '2026-04-02T08:00:00Z' },
    }));
    expect(citations([...group, ...next]).match(/2 records from one capture/g)).toHaveLength(2);
    expect(citations(together([field, page, earlier]).slice(0, 2))).not.toContain('one capture');
  });
  it('preserves a conflicting quote and refuses ambiguous links', () => {
    for (const change of [{ source_value: 'Black' }, { source_url: 'https://example.com/another' }, { value: 'Blue' },
      { source_slug: 'other' }, { source_observed_at: null }, { source_recorded_at: field.ingested_at },
      { source_observation_id: 'other' }, { observed_at: page.observed_at }, { independent_source: true },
      { source_extraction_method: null }, { source_capture_sha256: 'd'.repeat(64) }]) {
      expect(citations([page, { ...field, ...change }]).match(/<article /g)).toHaveLength(2);
    }
    expect(citations([page, { ...field, source_value: 'Black' }])).toContain('Black');
    expect(citations([field])).not.toContain('Captured <time');
  });
  it('identifies an older profile copy separately from the captured page', () => {
    const copy = { ...page, id: 'legacy', extraction_method: 'backfill-from-vehicles' };
    const html = citations([...together([page, earlier]), copy]);
    expect(html.match(/<article /g)).toHaveLength(2);
    expect(html.match(/Copied from a Nuke vehicle record/g)).toHaveLength(1);
    expect(html).toContain('/observation/legacy');
  });
  it('keeps the field reading and its limitations available when the listing is shown first', () => {
    fixture.provenance.data.observations = together([page, { ...field, content: 'Recorded field reading.', source_value: page.value }]);
    const html = render();
    expect(html).toContain('2 records from one capture');
    expect(html).toContain('Recorded field reading.');
    expect(html).toContain('not an independent confirmation');
    expect(html).toContain(field.source_recorded_at);
  });
  it('keeps the resolved field first and the underlying record inspectable in the full report', () => {
    fixture.provenance.data.observations = together([page, { ...field, source_value: page.value }]);
    fixture.provenance.data.canonical = { status: 'resolved', value: 'White', observation_id: field.id };
    const html = render();
    expect(html.match(/SOURCE REPORT · /g)).toHaveLength(1);
    expect(html).toContain('2 records from one capture');
    expect(html.indexOf('Inspect observation field')).toBeLessThan(html.indexOf('Inspect observation listing'));
    expect(html).toContain('Inspect observation field');
    expect(html).toContain('Inspect observation listing');
  });
});

it('keeps the source reachable without quoting a page title as a missing field reading', () => {
  fixture.provenance.data.observations = [{ id: 'empty-field', value: null, source_value: null,
    content: '1958 Chevrolet Bel Air Dealer Page', source_slug: 'gr_auto_gallery',
    source_url: 'https://www.grautogallery.com/vehicles/example' }];
  const renderCitations = () => renderToStaticMarkup(<FieldEvidencePopup vehicleId="vehicle" field="transmission"
    label="Transmission" value="" presentation="citations" />);
  const html = renderCitations();
  expect(html).toContain('This report has no recorded field reading.');
  expect(html).not.toContain('1958 Chevrolet Bel Air Dealer Page');
  expect(html).toContain('https://www.grautogallery.com/vehicles/example');
  expect(html).toContain('/vehicle/vehicle/observation/empty-field');
  Object.assign(fixture.provenance.data.observations[0], { value: '   ', source_value: 0 });
  expect(renderCitations()).toContain('<blockquote>0</blockquote>');
});
