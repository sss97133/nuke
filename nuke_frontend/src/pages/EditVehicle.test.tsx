// @vitest-environment jsdom
// The "Private Notes" box is the signed-in person's own vehicle_notes row: loaded, saved, left alone when unchanged,
// and never part of the update to the car, whose notes column is public text.
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { MemoryRouter, Route, Routes } from 'react-router-dom';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

type Row = { id: string; vehicle_id: string; user_id: string; source: string; note: string };
const db = vi.hoisted(() => ({
  notes: [] as Row[], writes: [] as Array<{ table: string; op: string; payload: any }>, failNotes: '' as '' | 'select' | 'write', navigate: vi.fn(),
}));
vi.mock('react-router-dom', async original => ({
  ...await original<typeof import('react-router-dom')>(), useNavigate: () => db.navigate,
}));
vi.mock('../lib/supabase', () => {
  const from = (table: string) => {
    let op = 'select'; let payload: any; const match: Record<string, unknown> = {};
    const run = async () => {
      if (op !== 'select') db.writes.push({ table, op, payload });
      if (table === 'vehicles') return { data: { id: 'car' }, error: null };
      if (table !== 'vehicle_notes') throw new Error(`Unexpected table ${table}`);
      if (db.failNotes === (op === 'select' ? 'select' : 'write')) return { data: null, error: { message: 'permission denied for table vehicle_notes' } };
      if (op === 'insert') db.notes.push({ id: `new-${db.notes.length}`, ...payload });
      const hits = op === 'insert' ? db.notes.slice(-1) : db.notes.filter(row => Object.entries(match).every(([k, v]) => (row as any)[k] === v));
      if (op === 'update') hits.forEach(row => Object.assign(row, payload));
      return { data: hits.at(-1) ?? null, error: null };
    };
    const query: any = {
      select: () => query, order: () => query, limit: () => query,
      eq: (column: string, value: unknown) => { match[column] = value; return query; },
      update: (p: any) => { op = 'update'; payload = p; return query; },
      insert: (p: any) => { op = 'insert'; payload = p; return query; },
      maybeSingle: run,
    };
    return query;
  };
  return { supabase: {
    auth: { getUser: async () => ({ data: { user: { id: 'me' } } }) },
    rpc: async () => ({ data: { id: 'car', user_id: 'me', make: 'Fixture', model: 'Coupe', year: 1973, notes: 'PUBLIC AD TEXT', maintenance_notes: 'oil' }, error: null }),
    from,
  } };
});
vi.mock('../services/timelineEventService', () => ({ TimelineEventService: { createVehicleEditEvent: vi.fn() } }));
vi.mock('../components/forms/VehicleMakeModelInput', () => ({ default: () => null }));
vi.mock('../components/forms/SeriesSelector', () => ({ default: () => null }));
vi.mock('../components/forms/TrimSelector', () => ({ default: () => null }));
import EditVehicle from './EditVehicle';

let root: Root, host: HTMLDivElement;
const mine = (note: string): Row => ({ id: 'n1', vehicle_id: 'car', user_id: 'me', source: 'vehicles.notes', note });
const box = () => host.querySelector<HTMLTextAreaElement>('textarea#notes')!;
const noteWrites = () => db.writes.filter(w => w.table === 'vehicle_notes');
const carWrites = () => db.writes.filter(w => w.table === 'vehicles');
const open = () => act(async () => root.render(
  <MemoryRouter initialEntries={['/vehicle/car/edit']}><Routes><Route path="/vehicle/:vehicleId/edit" element={<EditVehicle />} /></Routes></MemoryRouter>));
const type = (text: string) => act(async () => {
  Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value')!.set!.call(box(), text);
  box().dispatchEvent(new Event('input', { bubbles: true }));
});
const save = () => act(async () => { host.querySelector('form')!.requestSubmit(); });

beforeEach(() => {
  Object.assign(globalThis, { IS_REACT_ACT_ENVIRONMENT: true });
  db.notes = []; db.writes = []; db.failNotes = '';
  vi.spyOn(console, 'error').mockImplementation(() => {});
  host = document.body.appendChild(document.createElement('div'));
  root = createRoot(host);
});
afterEach(async () => { await act(async () => root.unmount()); host.remove(); vi.restoreAllMocks(); });

describe('the private notes box', () => {
  it('shows the person\'s own note for this car, not the car\'s public text or another row', async () => {
    db.notes = [{ ...mine('theirs'), id: 'n2', user_id: 'other' }, { ...mine('other car'), id: 'n3', vehicle_id: 'car-2' }, { ...mine('sent in'), id: 'n4', source: 'telegram' }];
    await open();
    expect(box().value).toBe('');
    expect(host.textContent).not.toContain('PUBLIC AD TEXT');
    await act(async () => root.unmount());
    root = createRoot(host);
    db.notes = [mine('ask less')];
    await open();
    expect(box().value).toBe('ask less');
  });

  it('saves a first note as one new row and later text into that row, and never into the car', async () => {
    await open();
    await type('ask less');
    await save();
    expect(noteWrites()).toEqual([{ table: 'vehicle_notes', op: 'insert', payload: { vehicle_id: 'car', user_id: 'me', source: 'vehicles.notes', note: 'ask less' } }]);
    await type('ask even less');
    await save();
    expect(db.notes.map(n => n.note)).toEqual(['ask even less']);
    expect(carWrites()).toHaveLength(2);
    for (const w of carWrites()) expect(w.payload).not.toHaveProperty('notes');
  });

  it('writes nothing for an unchanged box and keeps the row when the box is emptied', async () => {
    db.notes = [mine('ask less')];
    await open();
    await save();
    expect(noteWrites()).toEqual([]);
    expect(carWrites()).toHaveLength(1);
    await type('');
    await save();
    expect(noteWrites()).toEqual([{ table: 'vehicle_notes', op: 'update', payload: { note: '' } }]);
    expect(db.notes).toHaveLength(1);
  });

  it('changes nothing else when the note cannot be saved, and keeps the typed text', async () => {
    db.failNotes = 'write';
    await open();
    await type('ask less');
    await save();
    expect(carWrites()).toEqual([]);
    expect(host.textContent).toContain('Your private note was not saved');
    expect(box().value).toBe('ask less');
  });

  it('locks the box when the note could not be read, so a save cannot replace it', async () => {
    db.notes = [mine('ask less')];
    db.failNotes = 'select';
    await open();
    expect(box().disabled).toBe(true);
    await save();
    expect(noteWrites()).toEqual([]);
    expect(carWrites()).toHaveLength(1);
  });
});
