/// <reference types="vitest/config" />
import { defineConfig, type Plugin } from 'vite'
import react from '@vitejs/plugin-react'
import path from 'path'
import { readFileSync } from 'node:fs'
import { auctionEdition } from './src/pages/market/auctionArchiveStudy'

// The identity catalogue keeps each mark's provenance (notes, attribution, evidence, hashes, cut command) in the
// public file; the bundle carries only what the renderer reads. Build only: tests read the full record.
const IDENTITY_PROVENANCE = ['notes', 'attribution', 'evidenceDocuments', 'sourceAsset', 'source', 'evidence',
  'sourceSha256Base64', 'localSha256Base64', 'retrievedAt'];
const identityCatalogueProjection = (): Plugin => ({
  name: 'identity-catalogue-projection', enforce: 'pre', apply: 'build',
  transform(code, id) {
    if (!id.endsWith('/stacks/makes/vehicle-identities.json')) return null;
    const entries = (JSON.parse(code) as Record<string, unknown>[]).map(entry => {
      const runtime = Object.fromEntries(Object.entries(entry).filter(([key]) => !IDENTITY_PROVENANCE.includes(key)));
      if (runtime.cutout) runtime.cutout = true;
      return runtime;
    });
    return { code: JSON.stringify(entries), map: null };
  },
});

// Derive a small module from the same public snapshot that Stacks reads.
// No network or new capture at build time. Keep the projection out of
// unrelated routes, the main entry and the original public JSON.
const discoveryArchive = (): Plugin => ({
  name: 'discovery-archive',
  resolveId(id) { return id === 'virtual:discovery-archive' ? '\0' + id : null; },
  load(id) {
    if (id !== '\0virtual:discovery-archive') return null;
    const study = path.resolve(__dirname, 'public/stacks/bid-study-v1.json');
    const photos = path.resolve(__dirname, 'src/pages/stacks/bid-study-photos.generated.json');
    this.addWatchFile(study);
    this.addWatchFile(photos);
    const edition = auctionEdition(JSON.parse(readFileSync(study, 'utf8')), JSON.parse(readFileSync(photos, 'utf8')));
    return 'export default ' + JSON.stringify(edition);
  },
});

// https://vite.dev/config/
export default defineConfig({
  plugins: [identityCatalogueProjection(), discoveryArchive(), react()],
  // Expose both Vite-standard env vars and legacy names used in some deploy setups.
  // This lets production builds read `SUPABASE_URL` / `SUPABASE_ANON_KEY` if those are
  // what the platform provides, while still supporting `VITE_SUPABASE_*`.
  envPrefix: ['VITE_', 'SUPABASE_'],
  resolve: {
    alias: {
      '@': path.resolve(__dirname, './src'),
      '@docs': path.resolve(__dirname, './docs'),
    },
  },
  assetsInclude: ['**/*.md'],
  build: {
    // TODO(mcmaster-speed): inline critical (above-the-fold) CSS into the HTML payload.
    // Per docs/library/intellectual/studies/2026-05-24_mcmaster-carr-speed-benchmark-study.md,
    // McMaster inlines critical CSS to eliminate the render-blocking stylesheet request,
    // contributing to their <300ms FCP. Doctrine §2b cites this. Speed targets in
    // .claude/rules/frontend.md require FCP <500ms — inlining is the cheapest path.
    // Implementation: add `critters` plugin (~20 LOC). NOT done in this session because
    // it changes the build pipeline — requires Skylar's explicit go-ahead.
    chunkSizeWarningLimit: 1000,
    // Strip the maps chunk (1.2 MB / ~333 KB gzip) from entry-page preload.
    // Maps are only used on /map; preloading them on / and every other route
    // wastes bandwidth and slows perceived load. Lazy import handles fetching
    // on actual route entry. Other chunks keep their default preload behavior.
    modulePreload: {
      resolveDependencies: (_filename, deps) =>
        deps.filter((d) => !/\/maps-[^/]+\.(js|css)$/.test(d)),
    },
    rollupOptions: {
      output: {
        manualChunks(id) {
          // Vite's dynamic-import preload helper is imported by every chunk that lazy-loads anything. Left unassigned,
          // Rollup placed it in 'maps', so the entry and every route statically imported maps (Leaflet, ~150 KB
          // compressed, plus its stylesheet in <head>) on every page (measured 2026-10-19). Keep it with React.
          if (id.includes('vite/preload-helper')) return 'vendor';
          if (id.includes('node_modules')) {
            // THREE.JS — @react-three/* goes here (only used by wiring page, lazy-loaded).
            // Dependency is one-way: three→vendor (for React). No circular dep.
            // Keeping @react-three in vendor was causing three.js (888 KB) + maps (1.9 MB)
            // to load on EVERY page as transitive vendor dependencies.
            if (id.includes('@react-three') || id.includes('/tunnel-rat/')) return 'three';
            if (id.includes('three')) return 'three';

            // MAPS — @deck.gl/react and react-map-gl go here (only used by map tab, lazy-loaded).
            // Dependency is one-way: maps→vendor (for React). No circular dep.
            if (
              id.includes('@deck.gl/react') ||
              id.includes('react-map-gl') ||
              id.includes('leaflet') ||
              id.includes('maplibre-gl') ||
              id.includes('deck.gl') ||
              id.includes('@deck.gl/')
            ) return 'maps';

            // React ecosystem — stays in vendor (always needed)
            if (
              id.includes('use-sync-external-store') ||
              id.includes('/zustand/') ||
              id.includes('react-dom') ||
              id.includes('/react/')
            ) return 'vendor';

            // clsx is both a recharts dependency and the app's cn() helper (src/lib/utils.ts, used by CollapsibleWidget).
            // Left to the rule below it joined 'charts', so every CollapsibleWidget pulled all of recharts (~125 KB
            // compressed) onto the vehicle page (measured 2026-10-19). Keep it with React.
            if (id.includes('/clsx/')) return 'vendor';

            // Charts — lazy-loaded, only a few pages use recharts
            if (id.includes('recharts') || id.includes('d3-')) return 'charts';
            if (id.includes('@supabase/')) return 'supabase';
            if (id.includes('pdfjs-dist')) return 'pdf';
            if (id.includes('tesseract')) return 'tesseract';
          }
        },
      },
    },
    // Ensure production builds don't use eval
    target: 'esnext',
    minify: 'esbuild',
    // Use commonjs format for better compatibility
    commonjsOptions: {
      include: [/node_modules/],
      transformMixedEsModules: true,
    },
  },
  test: {
    // Pages print timestamps in the viewer's own zone (kit day()). Tests pin one zone so a fixture date renders the
    // same on a laptop in Las Vegas and on a CI runner; the kit test checks a second zone explicitly.
    env: { TZ: 'UTC' },
    setupFiles: ['./src/test-no-network.ts'],
    exclude: [
      '**/node_modules/**',
      '**/dist/**',
      '**/_archived/**',
      // Remote integration tests hit live prod (auth.uid(), RPCs, RLS) — they are
      // nondeterministic and break on schema drift unrelated to the PR under review,
      // so they do NOT belong in the per-PR unit gate. Run them with
      // `npm run test:integration` (or the nightly schedule). See frontend-tests.yml.
      'src/integration/**',
    ],
  },
  optimizeDeps: {
    // Only what a page imports. deck.gl stood here with no page using it, and version 10 of it does not bundle: the dev server exited on every
    // clean install from 2026-12-31 09:39Z on.
    include: [
      'maplibre-gl',
      'react-map-gl/maplibre',
    ],
  },
  server: {
    port: 5174,
    host: '0.0.0.0', // Allow access from any IP on the network
    strictPort: true,
    proxy: {
      '/api': {
        target: 'http://localhost:4000',
        changeOrigin: true,
        secure: false,
        configure: (proxy, _options) => {
          proxy.on('error', (err: any, _req, res: any) => {
            console.log('Proxy error:', err);
            if (!res.headersSent) {
              res.writeHead(500, {
                'Content-Type': 'application/json',
                'Access-Control-Allow-Origin': '*',
                'Access-Control-Allow-Methods': 'GET, POST, PUT, DELETE, OPTIONS',
                'Access-Control-Allow-Headers': 'Content-Type, Authorization',
              });
              res.end(JSON.stringify({
                error: 'Proxy Error',
                message: err.message,
                code: err.code || 'PROXY_ERROR'
              }));
            }
          });
          
          proxy.on('proxyReq', (_proxyReq, req: any, _res) => {
            console.log('Proxying request:', req.method, req.url);
          });
          
          proxy.on('proxyRes', (proxyRes: any, req: any, _res) => {
            console.log('Proxy response:', proxyRes.statusCode, req.url);
          });
        },
      },
      // Add a catch-all for better error handling
      '/proxy-health': {
        target: 'http://localhost:4000',
        changeOrigin: true,
        secure: false,
        rewrite: (path) => path.replace(/^\/proxy-health/, '/health')
      }
    },
  },
})
