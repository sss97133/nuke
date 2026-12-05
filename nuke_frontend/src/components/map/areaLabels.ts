import { feature } from 'topojson-client';
import type { GeometryCollection, Topology } from 'topojson-specification';
import type { FeatureCollection, Point } from 'geojson';
import { SUPABASE_URL } from '../../lib/env';
import { type ListingArea, states } from './listingQuery';

const sources = new Map<string, Promise<Topology>>();
export function loadTopology(level: 'states' | 'counties'): Promise<Topology> {
  let data = sources.get(level);
  if (!data) {
    data = fetch('/data/us-' + level + '-10m.json').then((r) => {
      if (!r.ok) throw Error('Area outlines are unavailable.');
      return r.json();
    }).catch((e) => {
      sources.delete(level);
      throw e;
    });
    sources.set(level, data);
  }
  return data;
}
type Point2 = [number, number];
type Shape = {
  geometry: { type: 'Polygon'; coordinates: number[][][] } | { type: 'MultiPolygon'; coordinates: number[][][][] };
};
/** One cartographic label in the widest interior span through the largest polygon. Never a vehicle location. */
export function labelAnchor(shape: Shape, alaska = false): Point2 | null {
  const polygons = shape.geometry.type === 'Polygon' ? [shape.geometry.coordinates] : shape.geometry.coordinates;
  const lon = (x: number) => alaska && x > 0 ? x - 360 : x;
  let best = 0;
  let anchor: Point2 | null = null;
  for (const rings of polygons) {
    const outer = rings[0];
    if (!outer?.length) continue;
    let area = 0, north = -90, south = 90;
    for (let i = 1; i < outer.length; i++) {
      const [x1, y1] = outer[i - 1], [x2, y2] = outer[i];
      area += lon(x1) * y2 - lon(x2) * y1;
      north = Math.max(north, y2);
      south = Math.min(south, y2);
    }
    if (Math.abs(area) <= best) continue;
    const lat = (north + south) / 2;
    const crossings: number[] = [];
    for (const ring of rings) {
      for (let i = 1; i < ring.length; i++) {
        const [x1, y1] = ring[i - 1], [x2, y2] = ring[i];
        if ((y1 > lat) !== (y2 > lat)) crossings.push(lon(x1) + (lon(x2) - lon(x1)) * (lat - y1) / (y2 - y1));
      }
    }
    crossings.sort((a, b) => a - b);
    let width = 0, point: Point2 | null = null;
    for (let i = 1; i < crossings.length; i += 2) {
      if (crossings[i] - crossings[i - 1] > width) {
        width = crossings[i] - crossings[i - 1];
        point = [(crossings[i] + crossings[i - 1]) / 2, lat];
      }
    }
    if (point) {
      best = Math.abs(area);
      anchor = point;
    }
  }
  return anchor;
}

export async function areaLabelPoints(
  level: 'state' | 'county' | 'zip',
  areas: ListingArea[],
  county?: string,
  signal?: AbortSignal,
): Promise<FeatureCollection<Point>> {
  const result: FeatureCollection<Point> = { type: 'FeatureCollection', features: [] };
  const matches = new Map(areas.map((a) => [a.key, a]));
  function add(id: string, point: Point2 | null) {
    const a = matches.get(id);
    if (a && point) {
      matches.delete(id);
      result.features.push({
        type: 'Feature',
        id,
        properties: { label: (level === 'state' ? a.key : a.label) + '\n' + a.count.toLocaleString('en-US') },
        geometry: { type: 'Point', coordinates: point },
      });
    }
  }
  if (level === 'zip') {
    if (!county || !/^\d{5}$/.test(county)) return result;
    const r = await fetch(
      SUPABASE_URL + '/storage/v1/object/public/map-data/geo/v1/county/' + county + '.geojson',
      { signal },
    );
    if (!r.ok) throw Error('ZIP labels are unavailable.');
    const data = await r.json() as { features: ({ id?: string | number; properties?: { GEOID?: string } } & Shape)[] };
    for (const f of data.features) {
      const key = String(f.id ?? f.properties?.GEOID ?? '');
      if (matches.has(key)) add(key, labelAnchor(f, county.startsWith('02')));
    }
    return result;
  }
  const name = level === 'state' ? 'states' : 'counties';
  const topology = await loadTopology(name);
  for (const g of (topology.objects[name] as GeometryCollection).geometries) {
    const id = String(g.id);
    const key = level === 'state' ? states.find((s) => s.fips === id)?.code : id;
    if (!key || !matches.has(key) || (g.type !== 'Polygon' && g.type !== 'MultiPolygon')) continue;
    const shape = feature(topology, g);
    if (
      shape.type === 'Feature' && (shape.geometry.type === 'Polygon' || shape.geometry.type === 'MultiPolygon')
    ) add(key, labelAnchor({ geometry: shape.geometry }, id.startsWith('02')));
  }
  return result;
}
