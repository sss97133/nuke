import { useEffect, useRef } from 'react';

const AWAY_MS = 60_000;

/** Calls `read` when the person comes back to a page that was out of sight for a minute or more: for what may have changed elsewhere meanwhile,
 *  such as photos added from the phone. Not a database channel: the database announces the changes of four tables only
 *  (scripts/ci/live-listeners.test.mjs), a channel on any other table hears nothing, and an open channel, whatever it listens to, keeps the
 *  database decoding its whole write log until minutes after the page is closed. */
export function useComeBack(read: () => unknown, on: boolean) {
  const latest = useRef(read);
  useEffect(() => { latest.current = read; });
  useEffect(() => {
    if (!on) return;
    let left: number | null = null;
    const seen = () => {
      if (document.visibilityState === 'hidden') { left = Date.now(); return; }
      if (left !== null && Date.now() - left >= AWAY_MS) void latest.current();
      left = null;
    };
    document.addEventListener('visibilitychange', seen);
    return () => document.removeEventListener('visibilitychange', seen);
  }, [on]);
}
