import { useEffect, useState } from 'react';
import { feature } from 'topojson-client';
import './map-area.css';
import type { GeometryCollection, Topology } from 'topojson-specification';
import { countBand, type ListingArea, states } from './listingQuery';

const northing = (lat: number) => -180 / Math.PI * Math.log(Math.tan(Math.PI / 4 + Math.PI * lat / 360));
type Shape = { key: string; name: string; path: string };
let savedShapes: Promise<Shape[]> | undefined;
function stateShapes(): Promise<Shape[]> {
  if (savedShapes) return savedShapes;
  savedShapes = fetch('/data/us-states-10m.json').then(async (response) => {
    if (!response.ok) throw Error('State outlines unavailable');
    const topology: Topology = await response.json();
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

/** The same state selection remains usable while the interactive map initializes, even without WebGL. */
export default function StateOverview(
  { areas, onChoose }: { areas: ListingArea[] | undefined; onChoose: (area: ListingArea) => void },
) {
  const [shapes, setShapes] = useState<Shape[]>([]);
  useEffect(() => {
    let current = true;
    stateShapes().then((shapes) => {
      if (current) setShapes(shapes);
    }).catch(() => {/* The vector map and area list remain available. */});
    return () => {
      current = false;
    };
  }, []);
  if (!shapes.length) return null;
  const results = new Map(areas?.map((a) => [a.key, a]));
  return (
    <svg
      className='lm-state-overview'
      role='group'
      aria-label='United States listing areas'
      viewBox={[-125, northing(50), 59, northing(24) - northing(50)].join(' ')}
    >
      {shapes.map((shape) => {
        const area = results.get(shape.key);
        const selectable = !!area || !areas;
        const select = () => {
          if (selectable) onChoose(area ?? { key: shape.key, label: shape.name, count: 0 });
        };
        return (
          <g key={shape.key}>
            <path
              d={shape.path}
              fill={area ? 'var(--lm-fill-' + countBand(area.count) + ')' : 'var(--area-land)'}
              role={selectable ? 'button' : undefined}
              tabIndex={selectable ? 0 : undefined}
              aria-label={shape.name + (area ? ', ' + area.count.toLocaleString('en-US') + ' vehicles' : '')}
              onClick={select}
              onKeyDown={(e) => {
                if (e.key === 'Enter' || e.key === ' ') {
                  e.preventDefault();
                  select();
                }
              }}
            >
              <title>{shape.name}{area ? ' · ' + area.count.toLocaleString('en-US') : ''}</title>
            </path>
          </g>
        );
      })}
    </svg>
  );
}
