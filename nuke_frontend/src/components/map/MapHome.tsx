import { lazy, Suspense } from 'react';
import { useLocation } from 'react-router-dom';
import MapListings from './MapListings';
import { ProtectedRoute } from '../auth/ProtectedRoute';
const AreaActivity = lazy(() => import('./OneMap'));
const Favorites = lazy(() => import('./MapFavorites'));

/** Keep existing area activity links, including saved camera and layer, on the same map route. */
export default function MapHome() {
  const { search } = useLocation();
  const p = new URLSearchParams(search);
  if (p.get('view') === 'favorites') {
    return <ProtectedRoute><Suspense fallback={null}><Favorites /></Suspense></ProtectedRoute>;
  }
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
