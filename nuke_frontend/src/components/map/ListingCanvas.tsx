import { useEffect, useRef, useState } from 'react';
import {
  type ExpressionSpecification,
  type GeoJSONSource,
  Map as GLMap,
  NavigationControl,
  type StyleSpecification,
} from 'maplibre-gl';
import { feature } from 'topojson-client';
import type { GeometryCollection } from 'topojson-specification';
import 'maplibre-gl/dist/maplibre-gl.css';
import './maplibreWorker';
import { zipBounds } from './oneMapService';
import {
  type CohortQuery,
  countBand,
  countBands,
  type ListingArea,
  type ListingCohort,
  states,
} from './listingQuery';

import { areaLabelPoints, loadTopology } from './areaLabels';
import { areaBaseStyle } from './areaBaseStyle';

const layers = { state: 'states', county: 'counties', zip: 'zctas' } as const;
const fields = { state: 'usps', county: 'fips', zip: 'zcta' } as const;
function listingStyle(container: HTMLElement): StyleSpecification {
  const base = areaBaseStyle(container);
  return {
    ...base,
    sources: { ...base.sources, counts: { type: 'geojson', data: { type: 'FeatureCollection', features: [] } } },
    layers: [
      ...base.layers,
      ...Object.entries(layers).flatMap(([key, layer]) => [
        {
          id: key + '-fill',
          type: 'fill' as const,
          source: 'bounds',
          'source-layer': layer,
          layout: { visibility: 'none' as const },
          paint: { 'fill-color': '#abc1c4', 'fill-opacity': 0.57 },
        },
        {
          id: key + '-outline',
          type: 'line' as const,
          source: 'bounds',
          'source-layer': layer,
          layout: { visibility: 'none' as const },
          paint: { 'line-color': '#476c78', 'line-width': 0.7, 'line-opacity': 0.65 },
        },
      ]),
      {
        id: 'counts',
        type: 'symbol',
        source: 'counts',
        layout: { 'text-field': ['get', 'label'], 'text-font': ['Arial'], 'text-size': 13, 'text-padding': 5 },
        paint: { 'text-color': '#103746', 'text-halo-color': '#fff', 'text-halo-width': 1.8 },
      },
    ],
  };
}

type Bounds = [number, number, number, number];
async function areaBounds(scope: CohortQuery): Promise<Bounds | null> {
  if (scope.p_zip) return zipBounds(scope.p_zip);
  const id = scope.p_county ?? states.find((s) => s.code === scope.p_state)?.fips;
  if (!id) return [-125, 24, -66, 50];
  const level = scope.p_county ? 'counties' : 'states';
  const topology = await loadTopology(level);
  const geo = (topology.objects[level] as GeometryCollection).geometries.find((g) => String(g.id) === id);
  if (!geo || (geo.type !== 'Polygon' && geo.type !== 'MultiPolygon')) return null;
  const shape = feature(topology, geo);
  if (shape.type !== 'Feature' || (shape.geometry.type !== 'Polygon' && shape.geometry.type !== 'MultiPolygon')) {
    return null;
  }
  const geometry = shape.geometry;
  const rings = geometry.type === 'Polygon' ? geometry.coordinates : geometry.coordinates.flat();
  const bounds: Bounds = [360, 90, -360, -90];
  for (const ring of rings) {
    for (const [lon, lat] of ring) {
      const x = id.startsWith('02') && lon > 0 ? lon - 360 : lon;
      bounds[0] = Math.min(bounds[0], x);
      bounds[1] = Math.min(bounds[1], lat);
      bounds[2] = Math.max(bounds[2], x);
      bounds[3] = Math.max(bounds[3], lat);
    }
  }
  return bounds;
}
export type Camera = { lng: number; lat: number; zoom: number };
type Props = {
  query: CohortQuery;
  data: ListingCohort | null;
  initialCamera?: Camera;
  onCamera: (camera: Camera) => void;
  onPainted: () => void;
  onArea: (level: NonNullable<ListingCohort['area_level']>, area: ListingArea) => void;
};
export default function ListingCanvas(props: Props) {
  const container = useRef<HTMLDivElement>(null);
  const mapRef = useRef<GLMap | null>(null);
  const callbacks = useRef(props);
  callbacks.current = props;
  const firstPlace = useRef(true);
  const [loadedMap, setLoadedMap] = useState<GLMap | null>(null);
  const [warning, setWarning] = useState('');
  const { p_state, p_county, p_zip } = props.query;
  useEffect(() => {
    if (!container.current) return;
    let map: GLMap;
    const camera = callbacks.current.initialCamera;
    try {
      map = new GLMap({
        container: container.current,
        style: listingStyle(container.current),
        center: camera ? [camera.lng, camera.lat] : [-98.5, 38.5],
        zoom: camera?.zoom ?? 3,
        minZoom: 1.4,
        maxZoom: 16,
        attributionControl: { compact: true },
      });
    } catch {
      setWarning('Map graphics are unavailable. Explore the same areas in the list.');
      return;
    }
    mapRef.current = map;
    map.addControl(new NavigationControl({ showCompass: false }), 'top-right');
    map.on('style.load', () => setLoadedMap(map));
    const firstGeography = () => {
      if (
        mapRef.current !== map || !map.getLayer('land') || !map.queryRenderedFeatures({ layers: ['land'] }).length
      ) return;
      map.off('render', firstGeography);
      callbacks.current.onPainted();
    };
    map.on('render', firstGeography);
    map.on('moveend', () => {
      const c = map.getCenter();
      callbacks.current.onCamera({ lng: c.lng, lat: c.lat, zoom: map.getZoom() });
    });
    const sizeObserver = new ResizeObserver(() => {
      if (mapRef.current === map) map.resize();
    });
    sizeObserver.observe(container.current);
    const areaAt = (point: { x: number; y: number }) => {
      const data = callbacks.current.data;
      if (!data?.area_level || !map.getLayer(data.area_level + '-fill')) return;
      const f = map.queryRenderedFeatures([point.x, point.y], { layers: [data.area_level + '-fill'] })[0];
      const area = f && data.areas.find((a) => a.key === f.properties[fields[data.area_level!]]);
      return area && { level: data.area_level, area };
    };
    map.on('click', (e) => {
      const result = areaAt(e.point);
      if (result) callbacks.current.onArea(result.level, result.area);
    });
    map.on('mousemove', (e) => {
      map.getCanvas().style.cursor = areaAt(e.point) ? 'pointer' : '';
    });
    return () => {
      sizeObserver.disconnect();
      mapRef.current = null;
      map.remove();
    };
  }, []);
  useEffect(() => {
    const map = mapRef.current;
    if (!map || map !== loadedMap) return;
    let stale = false;
    if (firstPlace.current && callbacks.current.initialCamera) {
      firstPlace.current = false;
      return;
    }
    firstPlace.current = false;
    areaBounds({ p_state, p_county, p_zip }).then((b) => {
      if (stale || !b) return;
      map.fitBounds(b, { padding: 28, duration: 0, maxZoom: 13 });
    }).catch(() => {
      if (!stale) setWarning('The area outline is unavailable. Its records are listed.');
    });
    return () => {
      stale = true;
    };
  }, [loadedMap, p_state, p_county, p_zip]);
  useEffect(() => {
    const map = mapRef.current;
    if (!map || map !== loadedMap) return;
    const data = props.data;
    const palette = getComputedStyle(map.getContainer());
    const fills = countBands.map((_, i) => palette.getPropertyValue('--lm-fill-' + i).trim());
    const fillFor = (count: number) => fills[countBand(count)];
    const level = data?.area_level ?? (p_zip ? 'zip' : p_county ? 'county' : 'state');
    for (const key of Object.keys(layers)) {
      const v = key === level ? 'visible' : 'none';
      map.setLayoutProperty(key + '-outline', 'visibility', v);
      map.setLayoutProperty(key + '-fill', 'visibility', v);
    }
    const key: ExpressionSpecification = ['get', fields[level]];
    const selected = level === 'zip' ? p_zip : level === 'county' ? p_county : p_state;
    const stateFips = p_state && states.find((s) => s.code === p_state)?.fips;
    if (level === 'county') {
      const restriction: ExpressionSpecification | null = stateFips ? ['==', ['get', 'state'], stateFips] : null;
      for (const part of ['fill', 'outline']) map.setFilter('county-' + part, restriction);
    }
    let color: string | ExpressionSpecification = '#f3f6f6';
    if (data?.area_level && data.areas.length) {
      const match: unknown[] = ['match', key];
      for (const area of data.areas) {
        match.push(area.key, fillFor(area.count));
      }
      match.push('#f3f6f6');
      color = match as ExpressionSpecification;
    } else if (selected && data?.total) {
      color = [
        'case',
        ['==', key, selected],
        fillFor(data.total),
        '#f3f6f6',
      ] as ExpressionSpecification;
    }
    map.setPaintProperty(level + '-fill', 'fill-color', color);
    const labels = map.getSource('counts') as GeoJSONSource;
    labels.setData({ type: 'FeatureCollection', features: [] });
    // Area names remain visible when the cohort has no count there. A measured
    // area gets one numeric label even if its polygon occurs in several tiles.
    for (const [name, sourceLayer] of Object.entries(layers)) {
      const current = name === data?.area_level && data.areas.length > 0;
      map.setFilter(
        'place-' + sourceLayer,
        current ? ['!', ['in', ['get', fields[level]], ['literal', data!.areas.map((a) => a.key)]]] : null,
      );
    }
    if (!data?.area_level || !data.areas.length) return;
    const ctl = new AbortController();
    areaLabelPoints(data.area_level, data.areas, p_county, ctl.signal).then((points) => {
      if (!ctl.signal.aborted && mapRef.current === map) labels.setData(points);
    }).catch(() => {
      if (!ctl.signal.aborted) setWarning('Area counts are available in the list.');
    });
    return () => ctl.abort();
  }, [loadedMap, props.data, p_state, p_county, p_zip]);
  return (
    <div className='lm-map-content'>
      <div className='lm-canvas' ref={container} aria-label='Map of listing areas' />
      {warning && <p className='lm-map-note' role='status'>{warning}</p>}
      {props.data?.area_level && (
        <div className='lm-legend' aria-label='Listing vehicle counts per area'>
          {countBands.map(({ label }, i) => (
            <span key={label}>
              <i className={'lm-band-' + i} />
              {label}
            </span>
          ))}
        </div>
      )}
    </div>
  );
}
