import { describe, expect, it, vi } from 'vitest';
import { areaLabelPoints, labelAnchor } from './areaLabels';

const rectangle = (x: number, y: number, x2: number, y2: number) => [[x, y], [x2, y], [x2, y2], [x, y2], [x, y]];

describe('area count placement', () => {
  it('places one label inside the largest part of a multipart area and outside holes', () => {
    const shape = { geometry: { type: 'MultiPolygon' as const, coordinates: [
      [rectangle(0, 0, 10, 10), rectangle(4, 2, 8, 8)], [rectangle(12, 12, 13, 13)],
    ] } };
    expect(labelAnchor(shape)).toEqual([2, 5]);
  });

  it('unwraps Alaska across the antimeridian', () => {
    expect(labelAnchor({ geometry: { type: 'Polygon', coordinates: [rectangle(178, 50, -178, 54)] } }, true))
      .toEqual([-180, 52]);
  });

  it('renders a counted ZIP once when its geography has repeated features', async () => {
    const f = { properties: { GEOID: '80202' }, geometry: { type: 'Polygon', coordinates: [rectangle(2, 3, 4, 5)] } };
    vi.stubGlobal('fetch', vi.fn().mockResolvedValue({ ok: true, json: () => ({ features: [f, f] }) }));
    try {
      const points = await areaLabelPoints('zip', [{ key: '80202', label: '80202', count: 1220 }], '08031');
      expect(points.features).toHaveLength(1);
      expect(points.features[0]).toMatchObject({ id: '80202', properties: { label: '80202\n1,220' } });
    } finally {
      vi.unstubAllGlobals();
    }
  });
});
