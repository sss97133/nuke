import { beforeEach, describe, expect, it, vi } from 'vitest';
const fixture = vi.hoisted(() => ({ query: null as any, rpc: vi.fn(), from: vi.fn(), viewer: null as string | null, authLoading: false, cachedData: null as any, isError: false }));
vi.mock('../../../contexts/AuthContext', () => ({ useAuthContext: () => ({ user: fixture.viewer ? { id: fixture.viewer } : null, loading: fixture.authLoading }) }));
vi.mock('@tanstack/react-query', () => ({ useQuery: (query: any) => { fixture.query = query; return { ...query, data: fixture.cachedData, isError: fixture.isError }; } }));
vi.mock('../../../lib/supabase', () => ({ supabase: { rpc: fixture.rpc, from: fixture.from } }));
import { bindEngineCanonical, ENGINE_PROPERTY_IDS, OPENING_FIELDS, useFieldProvenance, type FieldProvenance } from './useFieldProvenance';
import { PHYSICAL_READING_ROLES } from '../profileSourceClaims';
const vehicleId = 'local-public';
const field = 'engine_displacement_l';
const report = { id: 'local-winner', value: '2.5' };
const provenance = { field, vehicle_id: vehicleId, value: null, evidence: [], observations: [report] } as unknown as FieldProvenance;
const winner = { vehicle_id: vehicleId, property_id: ENGINE_PROPERTY_IDS[field], observation_id: report.id, structured_data: { [field]: 2.5 }, discriminator_value: '__single__' };

describe('existing canonical owner qualified by readable report', () => {
  it('isolates viewer caches and withholds stale provenance after a failed refresh', () => {
    fixture.viewer = 'owner'; fixture.authLoading = true; fixture.cachedData = provenance;
    expect(useFieldProvenance(vehicleId, field).data).toBeUndefined();
    expect(fixture.query.enabled).toBe(false);
    expect(fixture.query.queryKey).toEqual(['field-provenance', vehicleId, field, 'owner']);
    fixture.viewer = null; fixture.authLoading = false; fixture.isError = true;
    expect(useFieldProvenance(vehicleId, field).data).toBeUndefined();
    expect(fixture.query.queryKey).toEqual(['field-provenance', vehicleId, field, 'anonymous']);
    fixture.isError = false; fixture.cachedData = null;
  });
  it('binds the existing winner rather than a competing higher confidence report', () => {
    const data = { ...provenance, observations: [...provenance.observations, { id: 'other', value: '3', confidence: 1 }] };
    expect(bindEngineCanonical(vehicleId, field, data, [winner])).toEqual({ status: 'resolved', value: '2.5', observation_id: report.id });
  });
  it('withholds private, changed, ambiguous or differently scoped winners', () => {
    for (const rows of [[], [winner, winner], [{ ...winner, vehicle_id: 'other' }], [{ ...winner, property_id: ENGINE_PROPERTY_IDS.engine_configuration }], [{ ...winner, observation_id: 'not-readable' }], [{ ...winner, discriminator_value: 'other' }], [{ ...winner, structured_data: { [field]: 3 } }], [{ ...winner, structured_data: { [field]: '2.5' } }]]) {
      expect(bindEngineCanonical(vehicleId, field, provenance, rows).status).toBe('unknown');
    }
  });
  it('does not turn refused collections into a resolved claim', () => {
    expect(bindEngineCanonical(vehicleId, field, { ...provenance, coverage: { status: 'refused_input_limit' } as any }, [winner]).status).toBe('unknown');
  });
  it('does not read the view after denial, refusal or for a legacy field', async () => {
    for (const [key, data] of [[field, null], [field, { ...provenance, coverage: { status: 'refused_input_limit' } }], ['engine_size', provenance]] as const) {
      fixture.from.mockClear();
      fixture.rpc.mockReturnValue({ abortSignal: () => Promise.resolve({ data: { [key]: data }, error: null }) });
      useFieldProvenance(vehicleId, key);
      expect(await fixture.query.queryFn({ signal: new AbortController().signal })).toBe(data);
      expect(fixture.from).not.toHaveBeenCalled();
    }
  });
  it('keeps readable source reports when the canonical read fails', async () => {
    fixture.rpc.mockReturnValue({ abortSignal: () => Promise.resolve({ data: { [field]: provenance }, error: null }) });
    const query: any = { select: () => query, eq: () => query, limit: () => query, abortSignal: () => Promise.resolve({ data: null, error: new Error('unavailable') }) };
    fixture.from.mockReturnValue(query);
    useFieldProvenance(vehicleId, field);
    const data = await fixture.query.queryFn({ signal: new AbortController().signal });
    expect(data.canonical.status).toBe('unavailable');
    expect(data.observations).toEqual(provenance.observations);
  });
});

describe('the fields a page opens with, in one call', () => {
  const ask = (name: string, viewer: string | null = null, car = vehicleId): Promise<FieldProvenance | null> => {
    fixture.viewer = viewer;
    useFieldProvenance(car, name);
    return fixture.query.queryFn({ signal: new AbortController().signal });
  };
  beforeEach(() => {
    fixture.rpc.mockReset();
    fixture.rpc.mockImplementation((_reader: string, asked: { p_vehicle_id: string; p_fields: string[] }) => ({ abortSignal: () => Promise.resolve({
      data: Object.fromEntries(asked.p_fields.map(name => [name, { field: name, vehicle_id: asked.p_vehicle_id, observations: [] }])), error: null }) }));
  });
  it('asks for all of them once and hands each its own answer', async () => {
    const read = await Promise.all(OPENING_FIELDS.map(name => ask(name)));
    expect(read.map(answer => answer!.field)).toEqual(OPENING_FIELDS);
    expect(fixture.rpc.mock.calls).toEqual([['get_field_provenance_many', { p_vehicle_id: vehicleId, p_fields: OPENING_FIELDS }]]);
  });
  it('covers every field the record table reads a photo for', () => {
    expect(OPENING_FIELDS).toEqual(expect.arrayContaining(Object.keys(PHYSICAL_READING_ROLES)));
  });
  it('asks for a field opened by a tap alone, and again the next time', async () => {
    await ask('interior_color'); await ask('interior_color');
    expect(fixture.rpc.mock.calls.map(call => call[1].p_fields)).toEqual([['interior_color'], ['interior_color']]);
  });
  it('never hands one viewer or car the answer of another', async () => {
    const read = await Promise.all([ask('vin'), ask('vin', 'owner'), ask('vin', null, 'other-car')]);
    expect(fixture.rpc).toHaveBeenCalledTimes(3);
    expect(read.map(answer => answer!.vehicle_id)).toEqual([vehicleId, vehicleId, 'other-car']);
  });
  it('asks by itself for a field the one call did not reach', async () => {
    fixture.rpc.mockReturnValueOnce({ abortSignal: () => Promise.resolve({ data: { vin: { field: 'vin' }, transmission: null }, error: null }) });
    const read = await Promise.all([ask('vin'), ask('transmission'), ask('mileage'), ask('mileage', 'owner')]);
    expect(read.map(answer => answer?.field)).toEqual(['vin', undefined, 'mileage', 'mileage']);
    expect(fixture.rpc.mock.calls.map(call => call[1].p_fields)).toEqual([OPENING_FIELDS, OPENING_FIELDS, ['mileage']]);
  });
  it('asks for each field by itself when the one call fails, and fails only the field that is refused again', async () => {
    const refused = { abortSignal: () => Promise.resolve({ data: null, error: new Error('refused') }) };
    fixture.rpc.mockReturnValueOnce(refused).mockReturnValueOnce(refused);
    const read = await Promise.allSettled([ask('vin'), ask('mileage')]);
    expect(read.map(answer => answer.status)).toEqual(['rejected', 'fulfilled']);
    expect(fixture.rpc.mock.calls.map(call => call[1].p_fields)).toEqual([OPENING_FIELDS, ['vin'], ['mileage']]);
    expect((await ask('vin'))!.field).toBe('vin');
  });
});
