import React, { Suspense } from 'react';
import { BrowserRouter as Router, Route, Routes, useLocation, Navigate } from 'react-router-dom';
import { ThemeProvider } from './contexts/ThemeContext';
import { BrandingProvider } from './branding/BrandingContext';
import ModeAutoController from './branding/ModeAutoController';
import { AuthProvider } from './contexts/AuthContext';
import { ViewerWorkspace } from './components/auth/ViewerWorkspace';
import { ResearchVisitScope } from './hooks/useResearchProfileOpen';
import { ToastProvider } from './components/ui/Toast';
import { ToastProvider as OldToastProvider } from './hooks/useToast';
import { UploadStatusProvider } from './contexts/UploadStatusContext';
import { UploadProgressBar } from './components/UploadProgressBar';
import { PopupStackProvider } from './components/popups';
import GlobalUploadStatus from './components/GlobalUploadStatus';
import { SpeedInsights } from '@vercel/speed-insights/react';
import { Toaster } from 'react-hot-toast';
import AppLayout from './components/layout/AppLayout';
import LoadingSkeleton from './components/common/LoadingSkeleton';
import { DomainRoutes } from './routes/DomainRoutes';
import ErrorBoundary from './components/ErrorBoundary';
import { AuthErrorBoundary } from './components/auth/AuthErrorBoundary';
import { track } from './lib/track';
import { startBidPulse } from './lib/bidPulse';
import { startLiveFavicon } from './lib/liveFavicon';
import { MarbleMark } from './components/common/MarbleMark';

startLiveFavicon();
startBidPulse();
import { useAuth } from './hooks/useAuth';
import { readBrandFamilyMap } from './pages/market/brandFamilyRead';
import { isDiscoveryHome } from './lib/search/homeRoute';
const Discover = React.lazy(() => import('./pages/market/Discover'));
// After the page: it floats over every route, and no first view should wait for it.
const Orb = React.lazy(() => import('./pages/live/Orb').then(m => ({ default: m.Orb })));
const LiveFeed = React.lazy(() => import('./pages/live/LiveFeed'));
const HomePage = React.lazy(() => {
  // Start the map request while the rest of the homepage loads. Never prefetch
  // the market on a direct Feed, Garage or other tab visit.
  const tab = new URLSearchParams(window.location.search).get('tab');
  if (!tab || tab === 'market') {
    void readBrandFamilyMap();
  }
  return import('./pages/HomePage');
});
const LandingPage = React.lazy(() => import('./pages/landing/LandingPage'));
const ProductPage = React.lazy(() => import('./pages/landing/ProductPage'));
const WorkingConceptFolio = React.lazy(() => import('./pages/vehicle-profile/WorkingConceptFolio'));
const uuid = '[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}';
const conceptAddress = new RegExp('^/vehicle/(' + uuid + ')/?#working-concept-(' + uuid + ')$', 'i');
const MapHome = React.lazy(() => import('./components/map/MapHome'));
const VehicleShowcase = React.lazy(() => import('./pages/showcase/VehicleShowcase'));
const DeckPage = React.lazy(() => import('./pages/DeckPage'));
// A shared harness is the same current schedule; never regenerate it from manifest defaults.
const ShareWiring = React.lazy(() => import('./pages/WiringPlan'));
const AssetProfilePage = React.lazy(() => import('./pages/AssetProfile'));
const AssetDeclarePage = React.lazy(() => import('./pages/AssetDeclare'));
const HeldAssetsPage = React.lazy(() => import('./pages/HeldAssets'));
const ContributePage = React.lazy(() => import('./pages/contribute/ContributePage'));
const ShareTruck3D = React.lazy(() => import('./pages/ShareTruck3D'));

const LazyFallback = <div className="p-6"><LoadingSkeleton variant="card-list" count={6} ariaLabel="Loading page" /></div>;

const DiscoveryOpening = (
  <div className="discovery-opening" role="status">
    <div aria-hidden="true"><MarbleMark size={64} /></div>
    <span className="sr-only">Opening Nuke…</span>
  </div>
);

function PageOpening() {
  const { pathname, search } = useLocation();
  return pathname === '/' && isDiscoveryHome(new URLSearchParams(search)) ? DiscoveryOpening : LazyFallback;
}

/** `/` is the market visualizers. A find, a notebook, the archive, and projects keep the reader. */
function HomeGate() {
  const { user, loading } = useAuth();
  const params = new URLSearchParams(useLocation().search);
  if (isDiscoveryHome(params) && (params.get('tab') || params.get('find'))) {
    return (
      <Suspense fallback={DiscoveryOpening}>
        <AppLayout discovery><Discover /></AppLayout>
      </Suspense>
    );
  }
  // Legacy links use /?tab=map, but no such tab exists — the map is /map
  if (params.get('tab') === 'map') {
    return <Navigate to="/map" replace />;
  }
  if (loading) return LazyFallback;
  if (!user) {
    if (params.get('legacy_landing') === '1') {
      return <Suspense fallback={LazyFallback}><LandingPage /></Suspense>;
    }
    // /explore lands here with ?force_treemap=1; HomePage renders the treemap for it.
  }
  return (
    <AppLayout>
      <Suspense fallback={LazyFallback}><HomePage /></Suspense>
    </AppLayout>
  );
}

/**
 * RoutedApp — lives inside <Router> so it can use useLocation().
 * Passes location.key to ErrorBoundary so it resets on every navigation,
 * preventing stale error screens when the URL changes.
 */
function RoutedApp() {
  const location = useLocation();
  const concept = (location.pathname + location.hash).match(conceptAddress);

  // First-party funnel analytics: one page_view per route change (app_events)
  React.useEffect(() => {
    track('page_view');
  }, [location.pathname]);

  if (concept) return <ErrorBoundary resetKeys={[concept[0]]}><AuthErrorBoundary>
    <Suspense fallback={<p role="status">Opening the concept…</p>}>
      <WorkingConceptFolio key={concept[0]} vehicleId={concept[1].toLowerCase()} revisionId={concept[2].toLowerCase()} />
    </Suspense>
  </AuthErrorBoundary></ErrorBoundary>;

  return (
    <>
      <PopupStackProvider>
      <GlobalUploadStatus />

      <ErrorBoundary resetKeys={[location.pathname]}>
        <AuthErrorBoundary>
        <React.Suspense fallback={null}><Orb /></React.Suspense>
        <Routes>
          {/* ── Standalone pages (no AppLayout chrome) ── */}
          <Route path="/" element={<HomeGate />} />
          <Route path="/products/:slug" element={<Suspense fallback={LazyFallback}><ProductPage /></Suspense>} />
          {/* One map: new listings per county. /atlas was the point map; it now opens the same map. */}
          <Route path="/map" element={<Suspense fallback={LazyFallback}><div style={{ position: 'fixed', inset: 0 }}><MapHome /></div></Suspense>} />
          {/* the endless feed: no app chrome, the marble is the navigation */}
          <Route path="/feed" element={<Suspense fallback={LazyFallback}><LiveFeed /></Suspense>} />
          <Route path="/atlas" element={<Navigate to="/map" replace />} />
          <Route path="/showcase" element={<Suspense fallback={LazyFallback}><VehicleShowcase /></Suspense>} />
          <Route path="/showcase/:vehicleId" element={<Suspense fallback={LazyFallback}><VehicleShowcase /></Suspense>} />
          <Route path="/deck/:deckId" element={<Suspense fallback={LazyFallback}><DeckPage /></Suspense>} />
          {/* An asset that is not a vehicle (artwork, automobilia, memorabilia): one typed read, asset_profile_read (case ledger §21) */}
          <Route path="/assets/new" element={<Suspense fallback={LazyFallback}><AssetDeclarePage /></Suspense>} />
          <Route path="/assets/mine" element={<Suspense fallback={LazyFallback}><HeldAssetsPage /></Suspense>} />
          <Route path="/assets/:assetId" element={<Suspense fallback={LazyFallback}><AssetProfilePage /></Suspense>} />
          {/* Builder share view — zero-chrome public print package (receipt 2026-06-11_builder-share-view.md) */}
          <Route path="/share/wiring/:vehicleId" element={<Suspense fallback={LazyFallback}><ShareWiring /></Suspense>} />
          {/* Contributor link: a builder or previous owner answers from their phone, no account (contributor-intake) */}
          <Route path="/contribute/:token" element={<Suspense fallback={LazyFallback}><ContributePage /></Suspense>} />
          <Route path="/share/truck/:vehicleId" element={<Suspense fallback={LazyFallback}><ShareTruck3D /></Suspense>} />

          {/* ── App shell routes (with AppLayout) ── */}
          <Route path="/*" element={
            <AppLayout>
              <DomainRoutes />
            </AppLayout>
          } />
        </Routes>
        </AuthErrorBoundary>
      </ErrorBoundary>

      <UploadProgressBar />
      </PopupStackProvider>
    </>
  );
}

export default function App() {
  return (
    /* AuthProvider is outermost so every hook and page reads from the same
        single cached session — no per-component getSession() calls needed. */
    <AuthProvider>
    <ThemeProvider>
      <BrandingProvider>
      <ModeAutoController />
      <ToastProvider>
        <OldToastProvider>
          <UploadStatusProvider>
            <Router>
              <ResearchVisitScope><ViewerWorkspace fallback={<PageOpening />}>
                <RoutedApp />
              </ViewerWorkspace></ResearchVisitScope>
            </Router>
          </UploadStatusProvider>

          <Toaster position="top-right" />
          <SpeedInsights />
        </OldToastProvider>
      </ToastProvider>
      </BrandingProvider>
    </ThemeProvider>
    </AuthProvider>
  );
}


