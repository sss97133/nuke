import React from 'react';
import { createRoot } from 'react-dom/client';
import './index.css';
import SubdomainRouter from './SubdomainRouter';
import ErrorBoundary from './components/util/ErrorBoundary';
import { recoverMissingStyles, reloadForMissingScript } from './lib/missingPageFiles';
import { rememberServedHeading } from './lib/servedHeading';

// Recover from deploy drift where a cached entry bundle tries to import a now-missing chunk, and from a style file
// that comes late.
window.addEventListener('error', (e) => reloadForMissingScript(e.error ?? e.message));
window.addEventListener('unhandledrejection', (e) => reloadForMissingScript(e.reason));
recoverMissingStyles();

rememberServedHeading();
createRoot(document.getElementById('root')!).render(
  <React.StrictMode>
    <ErrorBoundary>
      <SubdomainRouter />
    </ErrorBoundary>
  </React.StrictMode>
);
