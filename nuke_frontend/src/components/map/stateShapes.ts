import { feature } from 'topojson-client';
import { loadTopology } from './areaLabels';
import type { GeometryCollection } from 'topojson-specification';
import { states } from './listingQuery';

export const northing = (lat: number) => -180 / Math.PI * Math.log(Math.tan(Math.PI / 4 + Math.PI * lat / 360));
export type Shape = { key: string; name: string; path: string };
let savedShapes: Promise<Shape[]> | undefined;
export function stateShapes(): Promise<Shape[]> {
  if (savedShapes) return savedShapes;
  savedShapes = loadTopology('states').then((topology) => {
    const objects = topology.objects.states as GeometryCollection;
    const shapes: Shape[] = [];
    for (const geometry of objects.geometries) {
      const state = states.find((s) => s.fips === String(geometry.id));
      if (!state || (geometry.type !== 'Polygon' && geometry.type !== 'MultiPolygon')) continue;
      const entry = feature(topology, geometry);
      if (
        entry.type !== 'Feature' || (entry.geometry.type !== 'Polygon' && entry.geometry.type !== 'MultiPolygon')
      ) continue;
      const polygons = entry.geometry.type === 'Polygon'
        ? [entry.geometry.coordinates]
        : entry.geometry.coordinates;
      const rings: string[] = [];
      for (const polygon of polygons) {
        for (const ring of polygon) {
          const points = ring.map(([lon, lat]) => {
            const y = northing(lat);
            return lon.toFixed(2) + ' ' + y.toFixed(2);
          });
          rings.push('M' + points.join('L') + 'Z');
        }
      }
      shapes.push({ key: state.code, name: state.name, path: rings.join('') });
    }
    return shapes;
  }).catch((e) => {
    savedShapes = undefined;
    throw e;
  });
  return savedShapes;
}
