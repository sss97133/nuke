import { createContext, useContext, useEffect, useLayoutEffect, useMemo, type ReactNode } from 'react';
import { useMatch } from 'react-router-dom';
import { useAuthContext } from '../contexts/AuthContext';
import { supabase } from '../lib/supabase';

const preferenceKey = (owner: string) => `nuke.research.web.${owner}`;

export function webResearchEnabled(owner: string): boolean {
  try { return localStorage.getItem(preferenceKey(owner)) === 'on'; }
  catch { return false; }
}

export function setWebResearchEnabled(owner: string, enabled: boolean): void {
  if (enabled) localStorage.setItem(preferenceKey(owner), 'on');
  else localStorage.removeItem(preferenceKey(owner));
}

interface Visit {
  vehicleId: string;
  owner: string | null | undefined;
  sent: boolean;
}
const VisitContext = createContext<Visit | null>(null);

// ViewerWorkspace remounts its children on sign-in and sign-out. Keep the
// binding above it so an account change can never create a second page visit.
export function ResearchVisitScope({ children }: { children: ReactNode }) {
  const vehicleId = useMatch('/vehicle/:vehicleId')?.params.vehicleId;
  const { user, loading } = useAuthContext();
  const owner = user?.id ?? null;
  const visit = useMemo<Visit | null>(() => vehicleId ? { vehicleId, owner: undefined, sent: false } : null, [vehicleId]);
  useLayoutEffect(() => {
    if (!visit || loading) return;
    if (visit.owner === undefined) visit.owner = owner && webResearchEnabled(owner) ? owner : null;
    else if (visit.owner !== owner) visit.owner = null;
  }, [loading, owner, visit]);
  return <VisitContext.Provider value={visit}>{children}</VisitContext.Provider>;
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
      const send = async () => {
        for (let attempt = 0; attempt < 2; attempt++) {
          if (current.owner !== owner || !webResearchEnabled(owner) || controller.signal.aborted) return;
          try {
            const { data, error } = await supabase.rpc('record_my_research_signals', {
              p_capture_user_id: owner, p_events: [event], p_client: 'web', p_surface: 'vehicle_profile',
            }).abortSignal(controller.signal);
            if (!error && data?.ok && data?.skipped === 0) return;
            if (!error || (error.code && !error.code.startsWith('5'))) break;
          } catch { /* transient transport failure */ }
        }
        if (!controller.signal.aborted) console.warn('[Research activity] Vehicle open could not be saved.');
      };
      void send();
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
