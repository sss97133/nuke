/**
 * Connect Instagram — the web copy of the iOS row in ConnectedAccountsView.swift.
 *
 * The server decides everything: instagram-connect /start?mode=json picks the organization the
 * signed-in account manages and answers {authorize_url}; a refusal (no managed organization,
 * ambiguous, bad return) hides the row. The callback brings the browser back to
 * /connected/instagram?instagram=connected|denied|error[&handle&posts].
 */

import { useEffect, useState } from 'react';
import { supabase, getSupabaseFunctionsUrl, SUPABASE_ANON_KEY } from '../../lib/supabase';

export const INSTAGRAM_PRETAP = 'Instagram may ask to switch account type — tap Change, then Creator.';

type StartResult = { ok: true; url: string } | { ok: false; status: number; message: string };

export async function startInstagramConnect(): Promise<StartResult> {
  const { data } = await supabase.auth.getSession();
  const token = data.session?.access_token;
  if (!token) return { ok: false, status: 401, message: 'Sign in to connect Instagram.' };
  const returnTo = `${window.location.origin}/connected/instagram`;
  try {
    const res = await fetch(
      `${getSupabaseFunctionsUrl()}/instagram-connect/start?mode=json&return_to=${encodeURIComponent(returnTo)}`,
      { headers: { Authorization: `Bearer ${token}`, apikey: SUPABASE_ANON_KEY } },
    );
    const body = await res.json().catch(() => ({}));
    if (res.ok && typeof body.authorize_url === 'string') return { ok: true, url: body.authorize_url };
    return { ok: false, status: res.status, message: body.message ?? body.error ?? `Instagram answered ${res.status}.` };
  } catch {
    return { ok: false, status: 0, message: 'Could not reach Nuke. Try again.' };
  }
}

/** The Instagram camera outline, drawn (no logo file is held in the repo). */
export function InstagramGlyph({ size = 22 }: { size?: number }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={1.8} aria-hidden="true">
      <rect x="3" y="3" width="18" height="18" rx="5" />
      <circle cx="12" cy="12" r="4" />
      <circle cx="17.3" cy="6.7" r="1" fill="currentColor" stroke="none" />
    </svg>
  );
}

/** One settings row: Instagram · Connect, with the pre-tap line under it. Renders nothing until the server says this account can connect. */
export function InstagramConnectRow() {
  const [state, setState] = useState<'checking' | 'ready' | 'hidden' | 'starting'>('checking');
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    let live = true;
    void startInstagramConnect().then((r) => { if (live) setState(r.ok ? 'ready' : 'hidden'); });
    return () => { live = false; };
  }, []);

  if (state === 'checking' || state === 'hidden') return null;

  const connect = async () => {
    setState('starting');
    setError(null);
    const r = await startInstagramConnect();
    if (r.ok) { window.location.assign(r.url); return; }
    setError(r.message);
    setState('ready');
  };

  return (
    <section aria-label="Connected accounts" style={{ marginBottom: 28 }}>
      <h2 style={{ fontSize: 'var(--text-callout, 14px)', color: 'var(--text-secondary)', fontWeight: 600, margin: '0 16px 8px' }}>Connected accounts</h2>
      <div className="card" style={{ padding: '0 16px', background: 'var(--surface)', border: '1px solid var(--border)' }}>
        <button
          type="button"
          onClick={() => void connect()}
          disabled={state === 'starting'}
          style={{
            display: 'flex', alignItems: 'center', gap: 12, width: '100%', padding: '16px 0',
            minHeight: 'var(--control-height, 44px)', background: 'none', border: 0, color: 'var(--text)',
            font: 'inherit', fontSize: 'var(--text-body, 15px)', textAlign: 'left', cursor: 'pointer',
          }}
        >
          <InstagramGlyph />
          <span style={{ flex: 1, fontWeight: 600 }}>Instagram</span>
          <span style={{ color: 'var(--accent)' }}>{state === 'starting' ? 'Opening…' : 'Connect'}</span>
        </button>
      </div>
      <p style={{ fontSize: 'var(--text-caption, 12px)', color: 'var(--text-secondary)', margin: '8px 16px 0', lineHeight: 1.45 }}>
        {INSTAGRAM_PRETAP}
      </p>
      {error && <p role="alert" style={{ fontSize: 'var(--text-caption, 12px)', color: 'var(--danger, #c0392b)', margin: '4px 16px 0' }}>{error}</p>}
    </section>
  );
}
