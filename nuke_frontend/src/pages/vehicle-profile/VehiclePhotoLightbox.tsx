/**
 * VehiclePhotoLightbox — Instagram-grade mechanics, evidence-grade content.
 *
 * Full-bleed photo viewer for the vehicle profile. C10: the image IS the
 * document; beside it rides the evidence rail (taken-at, source, day link,
 * vehicle, extracted vision atoms) and the chain terminates at the original
 * storage object (shelf 3).
 *
 * Mechanics: instant (render-endpoint sizes + neighbor preload), ←/→ arrows,
 * ESC / click-out closes, URL-addressable via ?photo=<image_id> (replaceState
 * — opening/closing never touches scroll position).
 *
 * Open from anywhere inside the profile: openVehiclePhoto(imageId).
 */
import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { publicResearchVehicleId, useResearchPhotoIntent } from '../../hooks/useResearchProfileOpen';
import { useAuthContext } from '../../contexts/AuthContext';
import { supabase } from '../../lib/supabase';
import { fetchVehicleImages } from '../../lib/fetchVehicleImages';
import { ViewerReadInvalidatedError } from '../../lib/viewerScopedInflight';
import { useVehicleProfile } from './VehicleProfileContext';
import { isBatHosted } from './auctionSequence';
import { useContributionDays } from './useContributionDays';
import { photoDayAt } from './vehicleDays';
import { VEHICLE_IMAGES_READ } from '../../lib/vehicleImageColumns';
import './VehiclePhotoLightbox.css';

const OPEN_EVENT = 'nuke:vehicle-photo-open';
const DAY_EVENT = 'nuke:vehicle-day-open';

/** Open the profile lightbox on a given vehicle_images.id. */
export function openVehiclePhoto(imageId: string): void {
  window.dispatchEvent(new CustomEvent(OPEN_EVENT, { detail: { imageId } }));
}

/** Open the profile lightbox by image URL (hero slots that only know the URL). */
export function openVehiclePhotoByUrl(imageUrl: string): void {
  window.dispatchEvent(new CustomEvent(OPEN_EVENT, { detail: { imageUrl } }));
}

/** Ask the barcode timeline to open the day drawer for a date. */
export function openVehicleDay(date: string): void {
  window.dispatchEvent(new CustomEvent(DAY_EVENT, { detail: { date } }));
}

export const VEHICLE_DAY_OPEN_EVENT = DAY_EVENT;

const DAYS_HIGHLIGHT_EVENT = 'nuke:vehicle-days-highlight';
/** Ask the barcode timeline to illuminate a set of days (null clears); the open day stays open. */
export function highlightVehicleDays(days: string[] | null): void {
  window.dispatchEvent(new CustomEvent(DAYS_HIGHLIGHT_EVENT, { detail: { days } }));
}
export const VEHICLE_DAYS_HIGHLIGHT_EVENT = DAYS_HIGHLIGHT_EVENT;

interface PhotoTarget { id?: string; url?: string; anchorId?: string; recordLoad?: (id: string) => void }

interface PhotoRow {
  id: string;
  image_url: string;
  taken_at: string | null;
  source: string | null;
}

interface DirectPhoto extends PhotoRow {
  is_duplicate: boolean | null;
  duplicate_of: string | null;
  is_external: boolean | null;
}

function listingPhotoKey(row: PhotoRow) {
  const listing = row.source === 'bat_import' || row.source === 'external_import';
  return listing && /^https?:\/\/[^/\s]/i.test(row.image_url)
    ? JSON.stringify([row.source, row.taken_at, row.image_url]) : null;
}

// Presentation only. Repeated copies of an external listing URL should take
// one step. Keep the precise record a citation opened, the complete URL (even
// its query), different sources and timestamps, and every personal capture.
function photoSequence(records: PhotoRow[]) {
  const links = new Map<string, number>();
  const frames: PhotoRow[] = [];
  const counts: number[] = [];
  const byId = new Map<string, { row: PhotoRow; index: number }>();
  for (const row of records) {
    const key = listingPhotoKey(row);
    let index = key ? links.get(key) : undefined;
    if (index === undefined) {
      index = frames.length;
      frames.push(row);
      counts.push(0);
      if (key) links.set(key, index);
    }
    counts[index]++;
    byId.set(row.id, { row, index });
  }
  return { frames, counts, byId };
}

function renderUrl(url: string, width: number, quality = 80): string {
  const marker = '/storage/v1/object/public/';
  const idx = url.indexOf(marker);
  if (idx < 0) return url;
  return `${url.slice(0, idx)}/storage/v1/render/image/public/${url.slice(idx + marker.length).split('?')[0]}?width=${width}&quality=${quality}&resize=contain`;
}

// Media can fail independently of the index. Keep the source link and the
// rest of the vehicle navigable. A retry rerequests only this display image.
function PhotoFrame({ url, loaded }: { url: string; loaded: (image: HTMLImageElement) => void }) {
  const [status, setStatus] = useState<'loading' | 'loaded' | 'failed'>('loading');
  return (
    <>
      {status === 'loading' && (
        <img src={renderUrl(url, 64, 40)} alt="" aria-hidden className="vp-photo-preview"
          onError={event => { event.currentTarget.hidden = true; }} />
      )}
      {status === 'failed' ? (
        <div className="vp-photo-failure">
          <span role="status">Image didn’t load.</span>
          <button onClick={() => setStatus('loading')}>Reload image</button>
        </div>
      ) : (
        <img src={renderUrl(url, 1260)} alt=""
          onLoad={event => { setStatus('loaded'); loaded(event.currentTarget); }}
          onError={() => setStatus('failed')} />
      )}
    </>
  );
}

function setPhotoParam(id: string | null): void {
  const url = new URL(window.location.href);
  if (id) url.searchParams.set('photo', id);
  else url.searchParams.delete('photo');
  window.history.replaceState(window.history.state, '', url.toString());
}

const SOURCE_LABELS: Record<string, string> = {
  user_upload: 'OWNER UPLOAD',
  owner_upload: 'OWNER UPLOAD',
  iphoto: 'OWNER ARCHIVE',
  ssd_blast: 'OWNER ARCHIVE',
  hd_archive: 'OWNER ARCHIVE',
  external_import: 'IMPORT',
  bat_import: 'BAT LISTING',
};

// Per-vehicle photo index cache (id-ordered by taken_at) for prev/next.
const photoIndexCache = new Map<string, PhotoRow[]>();
// Per-image vision atoms cache.
const atomsCache = new Map<string, Record<string, unknown> | null>();

const VehiclePhotoLightbox: React.FC<{ onDismiss?: () => void }> = ({ onDismiss }) => {
  const { vehicleId, vehicle } = useVehicleProfile();
  const { user, loading: viewerPending } = useAuthContext();
  const cacheKey = JSON.stringify([user?.id ?? null, vehicleId]);
  const beginPhoto = useResearchPhotoIntent(publicResearchVehicleId(vehicleId, vehicle));
  const [target, setTarget] = useState<PhotoTarget | null>(null);
  const days = useContributionDays(target ? vehicleId : undefined);
  const activeTarget = useRef<PhotoTarget | null>(null);
  const [photoIndex, setPhotoIndex] = useState<{
    key: string;
    rows: PhotoRow[];
    status: 'pending' | 'partial' | 'complete';
    request?: PhotoTarget;
  } | null>(null);
  const [direct, setDirect] = useState<{ key: string; request: PhotoTarget; row: DirectPhoto } | null>(null);
  const sequence = !viewerPending && photoIndex?.key === cacheKey && (!photoIndex.request || photoIndex.request === target) ? photoIndex : null;
  const records = sequence?.rows;
  const album = useMemo(() => records && photoSequence(records), [records]);
  const rows = album?.frames;
  const complete = sequence?.status === 'complete';
  const choose = useCallback((next: PhotoTarget, manual: boolean) => {
    if (manual) next.recordLoad = beginPhoto();
    activeTarget.current = next;
    setTarget(next);
  }, [beginPhoto]);
  const [readOutcome, setReadOutcome] = useState<{ target: PhotoTarget; key: string; outcome: 'unavailable' | 'empty' } | null>(null);
  const [atomRead, setAtomRead] = useState<{ key: string; value: Record<string, unknown> | null } | null>(null);
  const backdropRef = useRef<HTMLDivElement>(null);

  // ── Open via custom event or ?photo= on mount ──
  useEffect(() => {
    const onOpen = (e: Event) => {
      const d = (e as CustomEvent).detail || {};
      if (d.imageId) {
        const id = String(d.imageId);
        if (activeTarget.current?.id === id) choose({ ...activeTarget.current }, false);
        else choose({ id }, true);
        setPhotoParam(id);
      } else if (d.imageUrl) {
        const url = String(d.imageUrl);
        if (activeTarget.current?.url === url) choose({ ...activeTarget.current }, false);
        else choose({ url }, true);
      }
    };
    window.addEventListener(OPEN_EVENT, onOpen);
    return () => window.removeEventListener(OPEN_EVENT, onOpen);
  }, [choose]);

  useEffect(() => {
    const param = new URLSearchParams(window.location.search).get('photo');
    const next = param ? { id: param } : null;
    activeTarget.current = next;
    setTarget(next);
    if (!next) onDismiss?.();
  }, [onDismiss]);

  const close = useCallback(() => {
    activeTarget.current = null;
    setTarget(null);
    setPhotoParam(null);
    onDismiss?.();
  }, [onDismiss]);

  // Resolve URL-opens to an id once the index is available.
  const photoId = useMemo(() => {
    if (!target) return null;
    if (target.id) return target.id;
    if (target.url && rows) {
      const hit = rows.find(r => r.image_url === target.url);
      return hit ? hit.id : null;
    }
    return null;
  }, [target, rows]);

  // Keep ?photo= in sync once a URL-open resolves to an id.
  useEffect(() => {
    if (target?.url && photoId) setPhotoParam(photoId);
  }, [target, photoId]);

  // Read only the four index columns, in capture order, through the gallery's
  // viewer-scoped admission and paging. A preview is never a finished index.
  useEffect(() => {
    if (!target || !vehicleId || viewerPending) return;
    const cached = photoIndexCache.get(cacheKey);
    if (cached) {
      setPhotoIndex({ key: cacheKey, rows: cached, status: 'complete' });
      return;
    }
    let cancelled = false;
    let first: PhotoRow[] | undefined;
    fetchVehicleImages<PhotoRow>(vehicleId, 'id, image_url, taken_at, source', {
      order: 'oldest', fresh: true, requireComplete: true,
      onFirstPage: page => {
        if (cancelled) return;
        first = page.rows;
        setPhotoIndex({ key: cacheKey, rows: page.rows, status: 'pending', request: target });
      },
    }).then(data => {
      if (cancelled) return;
      // Concurrent inserts can push the same row onto two offset pages.
      if (new Set(data.map(row => row.id)).size !== data.length) throw new Error('Overlapping photo pages.');
      photoIndexCache.set(cacheKey, data);
      setPhotoIndex({ key: cacheKey, rows: data, status: 'complete' });
    }).catch(error => {
      if (cancelled) return;
      if (first && !(error instanceof ViewerReadInvalidatedError)) {
        setPhotoIndex({ key: cacheKey, rows: first, status: 'partial', request: target });
      } else {
        setPhotoIndex(null);
        setReadOutcome({ target, key: cacheKey, outcome: 'unavailable' });
      }
    });
    return () => { cancelled = true; };
  }, [target, vehicleId, cacheKey, viewerPending]);

  const selected = photoId ? album?.byId.get(photoId) : undefined;
  const source = !viewerPending && direct?.key === cacheKey ? direct : null;
  const cited = source?.request === target ? source.row : null;
  const anchorId = target?.anchorId ?? photoId ?? undefined;

  // Cleanup can retire the ID that a link names. Only borrow the position of
  // its exact, visible replacement. Never borrow its readings or cache the citation.
  const link = source?.row;
  const kept = complete && link?.id === anchorId && link?.is_external === true &&
    link.is_duplicate === true && link.duplicate_of ? album?.byId.get(link.duplicate_of) : undefined;
  const key = kept && link && listingPhotoKey(link);
  const relatedIndex = key && kept && key === listingPhotoKey(kept.row) ? kept.index : undefined;
  const anchorIndex = anchorId ? album?.byId.get(anchorId)?.index ?? relatedIndex : undefined;
  const index = selected?.index ?? (cited ? relatedIndex : undefined) ?? -1;
  const copies = complete && album && index >= 0 ? album.counts[index] : 0;

  const settled = sequence?.status === 'partial' || complete;

  // A directly cited record can be readable independently of the gallery.
  // Keep the existing vehicle-bound lookup isolated from the navigation cache.
  useEffect(() => {
    if (!settled || !target?.id || !vehicleId || index >= 0) return;
    let cancelled = false;
    Promise.resolve(supabase
      .from(VEHICLE_IMAGES_READ)
      .select('id, image_url, taken_at, source, is_duplicate, duplicate_of, is_external')
      .eq('id', target.id)
      .eq('vehicle_id', vehicleId)
      .maybeSingle())
      .then(({ data, error }) => {
        if (cancelled) return;
        if (error || (data !== null && (!data?.image_url || data.id !== target.id))) {
          setReadOutcome({ target, key: cacheKey, outcome: 'unavailable' });
        } else if (!data) {
          setReadOutcome({ target, key: cacheKey, outcome: 'empty' });
        } else {
          setDirect({ request: target, key: cacheKey, row: data as DirectPhoto });
        }
      }).catch(() => {
        if (!cancelled) setReadOutcome({ target, key: cacheKey, outcome: 'unavailable' });
      });
    return () => { cancelled = true; };
  }, [settled, target, vehicleId, index, cacheKey]);

  const current = selected?.row ?? cited;
  const atomsKey = current ? JSON.stringify([cacheKey, current.id]) : null;
  const atoms = atomRead?.key === atomsKey ? atomRead?.value : null;

  // ── Vision atoms for the current frame (cheap single-row query; omit when empty) ──
  useEffect(() => {
    if (!current || !atomsKey) return;
    const cached = atomsCache.get(atomsKey);
    if (cached !== undefined) { setAtomRead({ key: atomsKey, value: cached }); return; }
    let cancelled = false;
    supabase
      .from(VEHICLE_IMAGES_READ)
      .select('ai_scan_metadata')
      .eq('id', current.id)
      .maybeSingle()
      .then(({ data }: { data: { ai_scan_metadata?: { byok_deep_analysis?: Record<string, unknown> } } | null }) => {
        if (cancelled) return;
        const byok = data?.ai_scan_metadata?.byok_deep_analysis || null;
        atomsCache.set(atomsKey, byok);
        setAtomRead({ key: atomsKey, value: byok });
      });
    return () => { cancelled = true; };
  }, [current?.id, atomsKey]); // eslint-disable-line react-hooks/exhaustive-deps

  const go = useCallback((dir: -1 | 1) => {
    if (!complete || !rows || index < 0) return;
    const next = rows[index + dir];
    if (!next) return;
    // Going back to the opening photo restores the exact record and its readings.
    const id = anchorId && anchorIndex === index + dir ? anchorId : next.id;
    choose({ id, anchorId }, true);
    setPhotoParam(id);
  }, [complete, rows, index, choose, anchorId, anchorIndex]);

  // Match the listing card's horizontal swipe. Leave multi-touch and zoomed panning to the browser.
  const touch = useRef<{ x: number; y: number; id: number; target: PhotoTarget } | null>(null);
  const onTouchStart = (event: React.TouchEvent<HTMLDivElement>) => {
    const point = event.touches[0];
    touch.current = complete && target && event.target === event.currentTarget && event.touches.length === 1 &&
      (window.visualViewport?.scale ?? 1) <= 1
      ? { x: point.clientX, y: point.clientY, id: point.identifier, target } : null;
  };
  const onTouchEnd = (event: React.TouchEvent<HTMLDivElement>) => {
    const start = touch.current;
    touch.current = null;
    const point = event.changedTouches[0];
    if (!start || start.target !== target || event.touches.length || point?.identifier !== start.id ||
        (window.visualViewport?.scale ?? 1) > 1) return;
    const dx = point.clientX - start.x;
    if (Math.abs(dx) > 48 && Math.abs(dx) > 2 * Math.abs(point.clientY - start.y)) go(dx > 0 ? -1 : 1);
  };

  // ── Keyboard: ESC closes, arrows navigate ──
  useEffect(() => {
    if (!target) return;
    const handler = (e: KeyboardEvent) => {
      if (e.key === 'Escape') { e.stopPropagation(); close(); }
      else if (e.key === 'ArrowLeft') go(-1);
      else if (e.key === 'ArrowRight') go(1);
    };
    document.addEventListener('keydown', handler, true);
    return () => document.removeEventListener('keydown', handler, true);
  }, [target, close, go]);

  // ── Preload neighbors so arrows feel instant ──
  useEffect(() => {
    if (!complete || !rows || index < 0) return;
    for (const n of [rows[index - 1], rows[index + 1]]) {
      if (n?.image_url) { const img = new Image(); img.src = renderUrl(n.image_url, 1260); }
    }
  }, [complete, rows, index]);

  if (!target) return null;
  // URL-opens that don't resolve to an index row still get a viewer on the
  // raw URL (minimal rail) — never a dead click.
  const stageUrl = current?.image_url || target.url || null;
  if (!stageUrl) {
    // A fresh open (including the same id) must not inherit an ended request's status.
    const outcome = !viewerPending && readOutcome?.target === target && readOutcome.key === cacheKey ? readOutcome.outcome : null;
    const status = outcome === 'unavailable' ? 'Photo could not be read.' : outcome === 'empty' ? 'No photo available in this read.' : 'Reading photo…';
    return createPortal(
      <div ref={backdropRef} className="vp-photo-viewer vp-photo-status" role="dialog" aria-modal="true" aria-label="Photo viewer"
        onClick={(e) => { if (e.target === backdropRef.current) close(); }}>
        <div role="status">{status}</div>
        <button onClick={close} aria-label="Close photo viewer"
          className="vp-photo-control vp-photo-close">✕</button>
      </div>, document.body,
    );
  }

  const single = complete && !!current && rows?.length === 0;
  // The day this photo is part of, where the car was: only a photo of the complete gallery is part of one.
  const photoDay = single || (complete && index >= 0) ? photoDayAt(days, current?.taken_at) : null;
  const takenLabel = current?.taken_at
    ? new Date(current.taken_at).toLocaleString([], { year: 'numeric', month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit' })
    : null;
  // The existing index omits source_url; qualify only its retained source fact.
  const isImportClock = !!current && isBatHosted({ ...current, source_url: null });
  const sourceLabel = current?.source ? (SOURCE_LABELS[current.source] || String(current.source).toUpperCase().replace(/_/g, ' ')) : null;
  const v = vehicle as { year?: number; make?: string; model?: string } | null;
  const vehicleLabel = [v?.year, v?.make, v?.model].filter(Boolean).join(' ');
  const atomEntries: Array<[string, string]> = [];
  if (atoms) {
    for (const k of ['scene_type', 'build_phase_guess', 'work_activity', 'subject', 'notable_details']) {
      const val = (atoms as Record<string, unknown>)[k];
      if (typeof val === 'string' && val.trim()) atomEntries.push([k.replace(/_/g, ' ').toUpperCase(), val.trim()]);
    }
  }

  return createPortal(
    <div
      ref={backdropRef}
      className="vp-photo-viewer"
      onClick={(e) => { if (e.target === backdropRef.current) close(); }}
      role="dialog"
      aria-modal="true"
      aria-label="Photo viewer"
    >
      {/* Stage */}
      <div className="vp-photo-stage"
        onClick={(e) => { if (e.target === e.currentTarget) close(); }}
        onTouchStart={onTouchStart} onTouchEnd={onTouchEnd} onTouchCancel={() => { touch.current = null; }}>
        <PhotoFrame key={JSON.stringify([cacheKey, photoId, stageUrl])} url={stageUrl}
          loaded={image => {
            if (activeTarget.current === target && current && image.naturalWidth > 0) target.recordLoad?.(current.id);
          }} />
        {/* Prev / Next */}
        {complete && rows && index > 0 && (
          <button onClick={() => go(-1)} aria-label="Previous photo"
            className="vp-photo-control vp-photo-prev">
            {'<'}
          </button>
        )}
        {complete && rows && index >= 0 && index < rows.length - 1 && (
          <button onClick={() => go(1)} aria-label="Next photo"
            className="vp-photo-control vp-photo-next">
            {'>'}
          </button>
        )}
        {sequence && !complete && (
          <div className="vp-photo-position">
            <span role="status">{settled ? 'Photo sequence incomplete.' : 'Reading more photos…'}</span>
            {settled && (
              <button onClick={() => choose({ ...target }, false)}>
                Retry
              </button>
            )}
          </div>
        )}
        {/* Counter */}
        {complete && rows && (index >= 0 || single) && (
          <div className="vp-photo-position">
            {single ? 1 : index + 1} / {single ? 1 : rows.length}
          </div>
        )}
        <button onClick={close} aria-label="Close photo viewer"
          className="vp-photo-control vp-photo-close">
          ✕
        </button>
      </div>

      {/* The same evidence and original link stay with a photo on narrow screens. */}
      <div className="vp-photo-rail">
        {takenLabel && (
          <div className="vp-photo-clock">
            <div className="vp-photo-key">{isImportClock ? 'IMPORT CLOCK' : 'TAKEN'}</div>
            <div>{takenLabel}</div>
            {isImportClock && <div>Capture time unknown.</div>}
          </div>
        )}
        {sourceLabel && (
          <div className="vp-photo-source">
            <div className="vp-photo-key">SOURCE</div>
            <div>{sourceLabel}</div>
            {copies > 1 && <div className="vp-photo-copies">{copies} records share this URL</div>}
          </div>
        )}
        {photoDay && (
          <div className="vp-photo-day">
            <div className="vp-photo-key">PART OF</div>
            <button
              onClick={() => { close(); openVehicleDay(photoDay.day); }}
            >
              {photoDay.day} — {photoDay.n} PHOTO{photoDay.n === 1 ? '' : 'S'}
            </button>
          </div>
        )}
        {vehicleLabel && (
          <div className="vp-photo-secondary">
            <div className="vp-photo-key">VEHICLE</div>
            <div>{vehicleLabel.toUpperCase()}</div>
          </div>
        )}
        {atomEntries.length > 0 && (
          <div className="vp-photo-secondary">
            <div className="vp-photo-key">VISION ATOMS</div>
            {atomEntries.map(([k, val]) => (
              <div key={k} className="vp-photo-atom">
                <div className="vp-photo-key">{k}</div>
                <div>{val}</div>
              </div>
            ))}
          </div>
        )}
        {stageUrl && (
          <div className="vp-photo-original">
            <a
              href={stageUrl}
              target="_blank"
              rel="noopener noreferrer"
            >
              ORIGINAL ↗
            </a>
          </div>
        )}
      </div>
    </div>,
    document.body,
  );
};

export default VehiclePhotoLightbox;
