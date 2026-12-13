import { useCallback, useSyncExternalStore } from 'react';
import { useAuth } from '../../hooks/useAuth';
import { remember, type Look, type Subject } from './finds';

// Tab-local and partitioned by viewer. No cross-account browser interest
// totals, raw click stream, URLs, image data or account writes.
type History = { looks: Look[]; privateEbay: boolean };
const empty: History = { looks: [], privateEbay: false };
const cache = new Map<string, History>();
const listeners = new Set<() => void>();
function subscribe(listener: () => void) {
  listeners.add(listener);
  return () => { listeners.delete(listener); };
}
function read(key: string) {
  if (!key) return empty;
  const cached = cache.get(key);
  if (cached) return cached;
  let value = empty;
  try {
    const saved = JSON.parse(sessionStorage.getItem(key) ?? 'null');
    if (Array.isArray(saved?.looks) && typeof saved.privateEbay === 'boolean') {
      value = { privateEbay: saved.privateEbay, looks: saved.looks.slice(0,24).filter((l: Look) =>
        l && typeof l.id === 'string' && typeof l.make === 'string' &&
        typeof l.model === 'string' && typeof l.family === 'string' &&
        (l.year === null || Number.isInteger(l.year)) && Number.isFinite(l.at)) };
    }
  } catch { /* Private browsing can disable storage. */ }
  cache.set(key, value);
  return value;
}
function save(key: string, value: History) {
  if (!key) return;
  cache.set(key, value);
  try { sessionStorage.setItem(key, JSON.stringify(value)); } catch { /* Keep in memory. */ }
  listeners.forEach(fn => fn());
}
function useViewerKey() {
  const { user, loading } = useAuth();
  return loading ? '' : 'nuke:finds:1:' + (user?.id ?? 'guest');
}
export function useNoteLook() {
  const key = useViewerKey();
  return useCallback((car: Subject) => {
    if (!key) return;
    const history = read(key);
    save(key, { ...history, looks: remember(history.looks, car, Date.now()) });
  }, [key]);
}
export function useFindsHistory() {
  const key = useViewerKey();
  const data = useSyncExternalStore(subscribe, () => read(key), () => empty);
  return { ...data, ready: !!key, key,
    forget: () => save(key, { ...read(key), looks: [] }),
    setPrivateEbay: (on: boolean) => save(key, { ...read(key), privateEbay: on }),
  };
}
