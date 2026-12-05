import type { StyleSpecification } from 'maplibre-gl';
import './map-area.css';
import { BOUNDARY_TILES } from './oneMapService';

export function areaBaseStyle(container: HTMLElement): StyleSpecification {
  const palette = getComputedStyle(container);
  const color = (name: string) => palette.getPropertyValue('--area-' + name).trim();
  return {
    version: 8,
    sources: {
      bounds: {
        type: 'vector',
        tiles: [BOUNDARY_TILES],
        minzoom: 0,
        maxzoom: 9,
        attribution: 'Areas: U.S. Census Bureau, 2020',
      },
    },
    layers: [
      { id: 'background', type: 'background', paint: { 'background-color': color('water') } },
      {
        id: 'land',
        type: 'fill',
        source: 'bounds',
        'source-layer': 'states',
        paint: { 'fill-color': color('land') },
      },
      {
        id: 'state-lines',
        type: 'line',
        source: 'bounds',
        'source-layer': 'states',
        paint: { 'line-color': color('state-line'), 'line-width': 1, 'line-opacity': 0.7 },
      },
      {
        id: 'county-lines',
        type: 'line',
        source: 'bounds',
        'source-layer': 'counties',
        minzoom: 5,
        paint: { 'line-color': color('county-line'), 'line-width': 0.6, 'line-opacity': 0.65 },
      },
      ...([
        ['states', 'usps', 1, 5.5],
        ['counties', 'name', 5.5, 9],
        ['zctas', 'zcta', 9, 17],
      ] as const).map(([sourceLayer, label, minzoom, maxzoom]) => ({
        id: 'place-' + sourceLayer,
        type: 'symbol' as const,
        source: 'bounds',
        'source-layer': sourceLayer,
        minzoom,
        maxzoom,
        layout: {
          'text-field': ['get', label] as ['get', string],
          'text-font': ['Arial'],
          'text-size': 12,
          'text-padding': 7,
        },
        paint: { 'text-color': color('label'), 'text-halo-color': color('halo'), 'text-halo-width': 1.2 },
      })),
    ],
  };
}
