import { useEffect, useState } from 'react';
import './map-area.css';
import { countBand, type ListingArea } from './listingQuery';
import { northing, stateShapes, type Shape } from './stateShapes';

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
