// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import VehicleReferenceLibrary from './VehicleReferenceLibrary';

const reads = vi.hoisted(() => ({ from: vi.fn(), eq: vi.fn(), getVehicleDocuments: vi.fn(), getUserDocuments: vi.fn() }));
vi.mock('../../lib/supabase', () => ({ supabase: { from: reads.from } }));
vi.mock('../../services/referenceDocumentService', () => ({ ReferenceDocumentService: reads }));
vi.mock('../ui/Toast', () => ({ useToast: () => ({ showToast: vi.fn() }) }));
vi.mock('../image/ImageLightbox', () => ({ default: () => null }));
vi.mock('../ui/CollapsibleWidget', () => ({ CollapsibleWidget: ({ children }: React.PropsWithChildren) => <div>{children}</div> }));

let root: Root;
let el: HTMLDivElement;
beforeEach(() => {
  vi.clearAllMocks();
  Object.assign(globalThis, { IS_REACT_ACT_ENVIRONMENT: true });
  reads.from.mockImplementation(() => {
    const query = { select: () => query, eq: reads.eq, data: [], error: null };
    reads.eq.mockReturnValue(query);
    return query;
  });
  reads.getVehicleDocuments.mockResolvedValue([{ id: 'paper', document_type: 'service_manual', title: 'Linked history' }]);
  reads.getUserDocuments.mockResolvedValue([]);
  el = document.createElement('div');
  root = createRoot(el);
});
afterEach(async () => { await act(async () => root.unmount()); });

const render = (year: number | null, userId?: string) => act(async () => root.render(
  <VehicleReferenceLibrary vehicleId="one" year={year} make="Example" model="Special" userId={userId} />,
));

describe('factory library without a confirmed year', () => {
  it('sends no null year filter for an anonymous visitor', async () => {
    await render(null);
    expect(reads.from).not.toHaveBeenCalled();
    expect(reads.getVehicleDocuments).not.toHaveBeenCalled();
    expect(el.textContent).toBe('');
  });

  it('keeps linked reference documents available independently of the factory catalog', async () => {
    await render(null, 'reader');
    expect(reads.from).not.toHaveBeenCalled();
    expect(reads.getVehicleDocuments).toHaveBeenCalledWith('one');
    expect(el.textContent).toContain('Linked history');
    expect(el.textContent).not.toMatch(/Factory Library|Upload Reference Documents/);
  });

  it('resumes factory matching with the vehicle year once established', async () => {
    await render(null);
    await render(1989);
    expect(reads.from).toHaveBeenCalledWith('reference_libraries');
    expect(reads.eq).toHaveBeenCalledWith('year', 1989);
    expect(reads.eq).toHaveBeenCalledWith('make', 'Example');
  });
});
