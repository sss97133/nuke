import { useCallback, useSyncExternalStore } from 'react';
import { useAuth } from '../../hooks/useAuth';
import { activeProgress, advance, type Progress, type Step } from './discoveryGuide';
import { historyWindowMs, remember, type Look, type Subject } from './finds';

// Tab-local and partitioned by viewer. No cross-account browser interest
// totals, raw click stream, URLs, image data or account writes.
type History = { looks: Look[]; privateEbay: boolean; progress?: Progress; paused?: boolean };
const empty: History = { looks: [], privateEbay: false };
// The in-memory fallback belongs to the same storage context as the
// tab. A fresh context must not inherit another guest's cached choice.
const tabs = new WeakMap<Storage, Map<string, History>>();
const temporary = new Map<string, History>();
function currentTab() {
  try {
    let cache = tabs.get(sessionStorage);
    if (!cache) tabs.set(sessionStorage, cache = new Map());
    return cache;
  } catch { return temporary; }
}
const listeners = new Set<() => void>();
function subscribe(listener: () => void) {
  listeners.add(listener);
  return () => { listeners.delete(listener); };
}
function read(key: string) {
  if (!key) return empty;
  const cache = currentTab();
  const cached = cache.get(key);
  if (cached) return cached;
  let value = empty;
  try {
    const saved = JSON.parse(sessionStorage.getItem(key) ?? 'null');
    if (Array.isArray(saved?.looks) && typeof saved.privateEbay === 'boolean') {
      const now = Date.now();
      const looks = saved.looks.slice(0, 24).filter((l: Look) =>
        l && typeof l.id === 'string' && typeof l.make === 'string' &&
        typeof l.model === 'string' && typeof l.family === 'string' &&
        (l.year === null || Number.isInteger(l.year)) && Number.isFinite(l.at) && l.at <= now && now - l.at < historyWindowMs);
      value = saved.paused === true ? { privateEbay: saved.privateEbay, looks: [], paused: true } :
        { privateEbay: saved.privateEbay, progress: activeProgress(saved.progress, now), looks };
    }
  } catch { /* Private browsing can disable storage. */ }
  cache.set(key, value);
  return value;
}
function save(key: string, value: History) {
  if (!key) return;
  currentTab().set(key, value);
  try { sessionStorage.setItem(key, JSON.stringify(value)); } catch {
    // Don't revive a stale choice on reload if a quota blocks the new one.
    try { sessionStorage.removeItem(key); } catch { /* Keep in memory. */ }
  }
  listeners.forEach(fn => fn());
}
function useViewerKey() {
  const { user, loading } = useAuth();
  return loading ? '' : 'nuke:finds:1:' + (user?.id ?? 'guest');
}
export function useNoteLook() {
  const key = useViewerKey();
  return useCallback((car: Subject, step?: Step) => {
    if (!key) return;
    const history = read(key);
    if (history.paused) return;
    const at = Date.now();
    save(key, { ...history, looks: remember(history.looks, car, at),
      progress: advance(history.progress, step, at) });
  }, [key]);
}
export function useRecordStep() {
  const key = useViewerKey();
  return useCallback((step: Step | null) => {
    const history = read(key);
    if (!key || history.paused) return;
    save(key, { ...history, progress: step ? advance(history.progress, step, Date.now()) : undefined });
  }, [key]);
}

export function useFindsHistory() {
  const key = useViewerKey();
  const data = useSyncExternalStore(subscribe, () => read(key), () => empty);
  return { ...data, ready: !!key, key, progress: activeProgress(data.progress, Date.now()),
    forget: () => save(key, { ...read(key), looks: [], progress: undefined }),
    pause: (paused: boolean) => save(key, { privateEbay: read(key).privateEbay, paused, looks: [] }),
    setPrivateEbay: (on: boolean) => save(key, { ...read(key), privateEbay: on }),
  };
}
