import { describe, expect, it, vi } from 'vitest';

vi.mock('../supabase', () => ({ supabase: { rpc: vi.fn() } }));

import { makeStatsFromSuggestRows, mergeSuggestResults, resolveGroupPhrase, suggestRowsToResults } from './searchSuggest';
import { supabase } from '../supabase';

const rows = [
  { category: 'make', label: 'Chevrolet', value: 'Chevrolet', count: 215016 },
  { category: 'model', label: 'Chevrolet Camaro', value: 'Chevrolet\tCamaro', count: '7218' },
  { category: 'model', label: 'Mercedes-Benz 280SL', value: 'Mercedes-Benz\tSL\t280SL', count: 557 },
  { category: 'model', label: 'Land Rover Defender 90', value: 'Land Rover\tDefender\tDefender 90', count: 40 },
  { category: 'model', label: 'Broken', value: 'no-tabs', count: 1 },
  { category: 'vehicle', label: '1967 Ford Mustang', value: 'id', count: 0 },
];

describe('suggestRowsToResults', () => {
  it('turns make and model rows into market rows with the map address', () => {
    const out = suggestRowsToResults(rows);
    expect(out.map((r) => r.title)).toEqual(['Chevrolet', 'Chevrolet Camaro', 'Mercedes-Benz 280SL', 'Land Rover Defender 90']);
    expect(out.every((r) => r.type === 'tag')).toBe(true);
    const url = (i: number) => new URLSearchParams(String(out[i].metadata?.marketUrl).replace(/^\/\?/, ''));
    expect(url(0).get('make')).toBe('Chevrolet');
    expect(url(0).get('family')).toBeNull();
    expect([url(1).get('make'), url(1).get('family'), url(1).get('model')]).toEqual(['Chevrolet', 'Camaro', null]);
    expect([url(2).get('make'), url(2).get('family'), url(2).get('model')]).toEqual(['Mercedes-Benz', 'SL', '280SL']);
    expect([url(3).get('make'), url(3).get('family'), url(3).get('model')]).toEqual(['Land Rover', 'Defender', 'Defender 90']);
    expect(out[0].subtitle).toContain('215,016 VEHICLES');
    expect(out[1].subtitle).toBe('FAMILY · 7,218 SALES · CLICK TO VIEW IN MARKET');
    expect(out[2].subtitle).toBe('MODEL · 557 SALES · CLICK TO VIEW IN MARKET');
  });

  it('keeps at most two makes and six models', () => {
    const many = [
      ...Array.from({ length: 5 }, (_, i) => ({ category: 'make', label: `M${i}`, value: `M${i}`, count: 1 })),
      ...Array.from({ length: 9 }, (_, i) => ({ category: 'model', label: `B F${i}`, value: `B\tF${i}`, count: 1 })),
    ];
    const out = suggestRowsToResults(many);
    expect(out.filter((r) => r.metadata?.suggest === 'make')).toHaveLength(2);
    expect(out.filter((r) => r.metadata?.suggest === 'model')).toHaveLength(6);
  });
});

describe('mergeSuggestResults', () => {
  it('puts suggestions first and drops a later market row for the same address or title', () => {
    const sug = suggestRowsToResults(rows.slice(0, 2));
    const rest = [
      { id: sug[1].id, type: 'tag' as const, title: 'dup id', relevance_score: 1, metadata: { marketUrl: 'x' } },
      { id: 'market_scope:/other', type: 'tag' as const, title: 'chevrolet', relevance_score: 1, metadata: { marketUrl: '/other' } },
      { id: 'v1', type: 'vehicle' as const, title: 'Chevrolet', relevance_score: 1 },
    ];
    expect(mergeSuggestResults(sug, rest).map((r) => r.id)).toEqual([sug[0].id, sug[1].id, 'v1']);
    expect(mergeSuggestResults(sug, rest, 2)).toHaveLength(2);
  });
});

describe('makeStatsFromSuggestRows', () => {
  const porsche = [
    { category: 'make', label: 'Porsche', value: 'Porsche', count: 69980 },
    { category: 'model', label: 'Porsche 911', value: 'Porsche\t911', count: 19070 },
    { category: 'model', label: 'Porsche 911 Carrera', value: 'Porsche\t911\t911 Carrera', count: 4308 },
    { category: 'model', label: 'Other Porsche Thing', value: 'Other\tPorsche Thing', count: 9 },
  ];

  it('reads the make count and its families from the fold', () => {
    const stats = makeStatsFromSuggestRows('porsche', porsche);
    expect(stats?.make).toBe('Porsche');
    expect(stats?.total).toBe(69980);
    expect(stats?.topModels.map((m) => [m.model, m.count])).toEqual([['911', 19070], ['911 Carrera', 4308]]);
    const url = new URLSearchParams(String(stats?.topModels[1].url).replace(/^\/\?/, ''));
    expect([url.get('make'), url.get('family'), url.get('model')]).toEqual(['Porsche', '911', '911 Carrera']);
  });

  it('is null when the text is not a canonical make', () => {
    expect(makeStatsFromSuggestRows('Chevelle', porsche)).toBeNull();
  });
});

describe('model group rows', () => {
  it('turns a group row into a row that opens the group page with its record count', () => {
    const out = suggestRowsToResults([
      { category: 'group', label: 'GM full-size trucks (Chevrolet and GMC)', value: 'gm_ck', count: 58123 },
      { category: 'make', label: 'GMC', value: 'GMC', count: 19027 },
    ]);
    expect(out[0].title).toBe('GM full-size trucks (Chevrolet and GMC)');
    expect(out[0].subtitle).toBe('GROUP · 58,123 RECORDS · CLICK TO VIEW');
    expect(out[0].metadata?.marketUrl).toBe('/group/gm_ck');
    expect(out[1].title).toBe('GMC');
  });

  it('resolves an exact group phrase to its page and anything else to null', async () => {
    const rpc = supabase.rpc as unknown as ReturnType<typeof vi.fn>;
    rpc.mockResolvedValueOnce({ data: [{ group_key: 'gm_ck_gen3', label: 'x', records: 1 }], error: null });
    expect(await resolveGroupPhrase(' squarebody ')).toBe('/group/gm_ck_gen3');
    expect(rpc).toHaveBeenLastCalledWith('model_group_by_alias', { p_text: 'squarebody' });
    rpc.mockResolvedValueOnce({ data: [], error: null });
    expect(await resolveGroupPhrase('mustang')).toBeNull();
    rpc.mockRejectedValueOnce(new Error('down'));
    expect(await resolveGroupPhrase('c10')).toBeNull();
    expect(await resolveGroupPhrase('')).toBeNull();
  });
});
