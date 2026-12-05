import { createContext, useCallback, useContext, useEffect, useLayoutEffect, useMemo, type ReactNode } from 'react';
import { useMatch } from 'react-router-dom';
import { useAuthContext } from '../contexts/AuthContext';
import { supabase } from '../lib/supabase';

type WebResearchKind = 'profiles' | 'photos';
const preferenceKey = (owner: string, kind: WebResearchKind) =>
  kind === 'profiles' ? `nuke.research.web.${owner}` : `nuke.research.web.photos.${owner}`;

export function webResearchEnabled(owner: string, kind: WebResearchKind = 'profiles'): boolean {
  try { return localStorage.getItem(preferenceKey(owner, kind)) === 'on'; }
  catch { return false; }
}

export function setWebResearchEnabled(owner: string, enabled: boolean, kind: WebResearchKind = 'profiles'): void {
  if (enabled) localStorage.setItem(preferenceKey(owner, kind), 'on');
  else localStorage.removeItem(preferenceKey(owner, kind));
}

interface Visit {
  vehicleId: string;
  owner: string | null | undefined;
  photoOwner: string | null | undefined;
  sent: boolean;
}
const VisitContext = createContext<Visit | null>(null);

// ViewerWorkspace remounts its children on sign-in and sign-out. Keep the
// binding above it so an account change can never create a second page visit.
export function ResearchVisitScope({ children }: { children: ReactNode }) {
  const vehicleId = useMatch('/vehicle/:vehicleId')?.params.vehicleId;
  const { user, loading } = useAuthContext();
  const owner = user?.id ?? null;
  const visit = useMemo<Visit | null>(() => vehicleId ? { vehicleId, owner: undefined, photoOwner: undefined, sent: false } : null, [vehicleId]);
  useLayoutEffect(() => {
    if (!visit || loading) return;
    if (visit.owner === undefined) visit.owner = owner && webResearchEnabled(owner) ? owner : null;
    else if (visit.owner !== owner) visit.owner = null;
    if (visit.photoOwner === undefined) visit.photoOwner = owner && webResearchEnabled(owner, 'photos') ? owner : null;
    else if (visit.photoOwner !== owner) visit.photoOwner = null;
  }, [loading, owner, visit]);
  return <VisitContext.Provider value={visit}>{children}</VisitContext.Provider>;
}

type WebEvent = {
  id: string; session_id: string; at: string; item_id: string; vehicle_id: string;
  source: string; kind: string; image_id?: string;
};

async function sendWebResearch(owner: string, event: WebEvent, signal: AbortSignal, allowed: () => boolean) {
  for (let attempt = 0; attempt < 2; attempt++) {
    if (signal.aborted || !allowed()) return;
    try {
      const { data, error } = await supabase.rpc('record_my_research_signals', {
        p_capture_user_id: owner, p_events: [event], p_client: 'web', p_surface: 'vehicle_profile',
      }).abortSignal(signal);
      if (!error && data?.ok && data?.skipped === 0) return;
      if (!error || (error.code && !error.code.startsWith('5'))) break;
    } catch { /* transient transport failure */ }
  }
  if (!signal.aborted) console.warn('[Research activity] Open could not be saved.');
}

export function publicResearchVehicleId(id: string | null | undefined, vehicle: {
  id?: string; is_public?: boolean | null; deleted_at?: string | null; merged_into_vehicle_id?: string | null; listing_kind?: string | null;
} | null) {
  return id && vehicle?.id === id && vehicle.is_public === true && !vehicle.deleted_at &&
    !vehicle.merged_into_vehicle_id && vehicle.listing_kind !== 'non_vehicle_item' ? id : null;
}

// Capture intent when the viewer is explicitly opened or advanced. A copied
// deep link, page mount, thumbnail load or prefetched neighbor has no callback.
export function useResearchPhotoIntent(publicVehicle: string | null) {
  const visit = useContext(VisitContext);
  const { user } = useAuthContext();
  const owner = user?.id ?? null;
  const session = useMemo<{ id?: string; controller: AbortController }>(() => ({ controller: new AbortController() }), [visit, owner]);
  useEffect(() => {
    session.controller = new AbortController();
    return () => session.controller.abort();
  }, [session]);
  return useCallback(() => {
    if (!visit || !owner || visit.vehicleId !== publicVehicle || !publicVehicle) return;
    const signal = session.controller.signal;
    const allowed = () => visit.photoOwner === owner && webResearchEnabled(owner, 'photos');
    if (!allowed() || signal.aborted || document.visibilityState !== 'visible') return;
    const sessionId = session.id ??= crypto.randomUUID();
    let recorded = false;
    return (imageId: string) => {
      if (recorded || !allowed() || signal.aborted || document.visibilityState !== 'visible') return;
      recorded = true;
      void sendWebResearch(owner, {
        id: crypto.randomUUID(), at: new Date().toISOString(), session_id: sessionId,
        item_id: `image:${imageId}`, image_id: imageId, vehicle_id: publicVehicle, kind: 'photo_open', source: 'nuke_web',
      }, signal, allowed);
    };
  }, [visit, owner, session, publicVehicle]);
}

export function useResearchProfileOpen(publicVehicle: string | null) {
  const current = useContext(VisitContext);
  const { user } = useAuthContext();
  const owner = user?.id ?? null;
  const sessionId = useMemo(() => owner ? crypto.randomUUID() : null, [owner]);
  useEffect(() => {
    if (!current || !owner || !sessionId || publicVehicle !== current.vehicleId) return;
    const record = () => {
      if (document.visibilityState !== 'visible' || current.owner !== owner || current.sent || !webResearchEnabled(owner)) return;
      current.sent = true;
      const event = {
        id: crypto.randomUUID(), session_id: sessionId, at: new Date().toISOString(),
        item_id: `vehicle:${publicVehicle}`, vehicle_id: publicVehicle, source: 'nuke_web', kind: 'open_profile',
      };
      // A brief retry uses the exact event. Nothing is queued across navigation, sign-out or opt-out.
      void sendWebResearch(owner, event, controller.signal, () => current.owner === owner && webResearchEnabled(owner));
    };
    const controller = new AbortController();
    // Wait one frame so a StrictMode effect replay cannot consume this visit.
    const frame = window.requestAnimationFrame(record);
    document.addEventListener('visibilitychange', record);
    return () => {
      window.cancelAnimationFrame(frame);
      document.removeEventListener('visibilitychange', record);
      controller.abort();
    };
  }, [current, publicVehicle, owner, sessionId]);
}
