import { lazy, Suspense } from 'react';
import { useLocation } from 'react-router-dom';
import MapListings from './MapListings';
const AreaActivity = lazy(() => import('./OneMap'));

/** Keep existing area activity links, including saved camera and layer, on the same map route. */
export default function MapHome() {
  const { search } = useLocation();
  const p = new URLSearchParams(search);
  const activity = p.get('view') === 'activity' ||
    (!p.has('view') && !p.has('q') && ['layer', 'window', 'lng', 'lat', 'z', 'zip'].some((k) => p.has(k)));
  return activity
    ? (
      <Suspense fallback={null}>
        <AreaActivity />
      </Suspense>
    )
    : <MapListings />;
}
