// @vitest-environment jsdom
import { act, StrictMode } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import OAuthCallback from './OAuthCallback';

const mocks = vi.hoisted(() => ({ getSession: vi.fn(), onAuthStateChange: vi.fn(), navigate: vi.fn(), unsubscribe: vi.fn() }));
vi.mock('../../lib/supabase', () => ({ supabase: { auth: mocks } }));
vi.mock('react-router-dom', () => ({ useNavigate: () => mocks.navigate }));

const session = { user: { id: 'signed-in-user' } };
let host: HTMLDivElement, root: Root;
let authEvent: (event: string, session: unknown) => void;
beforeEach(() => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true);
  vi.clearAllMocks();
  mocks.getSession.mockResolvedValue({ data: { session }, error: null });
  mocks.onAuthStateChange.mockImplementation(listener => {
    authEvent = listener;
    return { data: { subscription: { unsubscribe: mocks.unsubscribe } } };
  });
  sessionStorage.clear();
  window.history.replaceState({}, '', '/auth/callback');
  host = document.createElement('div'); document.body.append(host); root = createRoot(host);
});
afterEach(async () => { await act(async () => root.unmount()); host.remove(); vi.unstubAllGlobals(); });
async function render(strict = false) {
  await act(async () => root.render(strict ? <StrictMode><OAuthCallback /></StrictMode> : <OAuthCallback />));
}

describe('OAuth return to Nuke', () => {
  it('completes once when sign-in and session initialization both finish', async () => {
    let resolve!: (result: unknown) => void;
    mocks.getSession.mockReturnValue(new Promise(result => { resolve = result; }));
    sessionStorage.setItem('login_return_url', '/profile?tab=vehicles');
    await render();
    await act(async () => authEvent('SIGNED_IN', session));
    await act(async () => resolve({ data: { session }, error: null }));
    expect(mocks.navigate).toHaveBeenCalledTimes(1);
    expect(mocks.navigate).toHaveBeenCalledWith('/profile?tab=vehicles', { replace: true });
    expect(sessionStorage.getItem('login_return_url')).toBeNull();
  });

  it('waits for initialization before treating an absent session as a failed sign-in', async () => {
    let resolve!: (result: unknown) => void;
    mocks.getSession.mockReturnValue(new Promise(result => { resolve = result; }));
    sessionStorage.setItem('login_return_url', '/profile');
    await render();
    expect(mocks.navigate).not.toHaveBeenCalled();
    await act(async () => resolve({ data: { session: null }, error: null }));
    expect(mocks.navigate).toHaveBeenCalledWith('/login?error=oauth_failed&returnUrl=%2Fprofile', { replace: true });
  });

  it.each(['?error=access_denied', '#error=access_denied'])(
    'returns a cancelled authorization to the original Apple/accounting sign-in: %s', async suffix => {
      window.history.replaceState({}, '', '/auth/callback' + suffix);
      sessionStorage.setItem('login_return_url', '/accounting');
      sessionStorage.setItem('login_retry_url', '/login?returnUrl=%2Faccounting&provider=apple');
      await render();
      const target = new URL(mocks.navigate.mock.calls[0][0], window.location.origin);
      expect(target.pathname).toBe('/login');
      expect(target.searchParams.get('error')).toBe('oauth_failed');
      expect(target.searchParams.get('returnUrl')).toBe('/accounting');
      expect(target.searchParams.get('provider')).toBe('apple');
      expect(mocks.getSession).not.toHaveBeenCalled();
      expect(sessionStorage.getItem('login_retry_url')).toBeNull();
    },
  );

  it.each(['?error=access_denied', '#error=access_denied'])(
    'preserves the Apple/accounting retry through StrictMode effect replay: %s', async suffix => {
      window.history.replaceState({}, '', '/auth/callback' + suffix);
      sessionStorage.setItem('login_return_url', '/accounting');
      sessionStorage.setItem('login_retry_url', '/login?returnUrl=%2Faccounting&provider=apple');
      await render(true);
      expect(mocks.navigate).toHaveBeenCalledTimes(1);
      const target = new URL(mocks.navigate.mock.calls[0][0], window.location.origin);
      expect(target.searchParams.get('returnUrl')).toBe('/accounting');
      expect(target.searchParams.get('provider')).toBe('apple');
      expect(target.searchParams.get('error')).toBe('oauth_failed');
      expect(mocks.getSession).not.toHaveBeenCalled();
    },
  );

  it('ignores the disposed StrictMode request while completing the active sign-in once', async () => {
    const resolve: Array<(result: unknown) => void> = [];
    mocks.getSession.mockImplementation(() => new Promise(result => { resolve.push(result); }));
    sessionStorage.setItem('login_return_url', '/profile?tab=vehicles');
    await render(true);
    expect(mocks.getSession).toHaveBeenCalledTimes(2);
    await act(async () => resolve[0]({ data: { session: null }, error: null }));
    expect(mocks.navigate).not.toHaveBeenCalled();
    await act(async () => authEvent('SIGNED_IN', session));
    await act(async () => resolve[1]({ data: { session }, error: null }));
    expect(mocks.navigate).toHaveBeenCalledTimes(1);
    expect(mocks.navigate).toHaveBeenCalledWith('/profile?tab=vehicles', { replace: true });
  });

  it.each(['https://other.example/', '//other.example/', '/\\other.example/', '/\n/other.example/'])(
    'ignores unsafe saved destinations: %s', async path => {
      sessionStorage.setItem('login_return_url', path);
      await render();
      expect(mocks.navigate).toHaveBeenCalledWith('/', { replace: true });
    },
  );

  it('ignores an external saved retry URL', async () => {
    mocks.getSession.mockRejectedValue(new Error('Session request failed'));
    sessionStorage.setItem('login_retry_url', 'https://other.example/login');
    await render();
    expect(mocks.navigate).toHaveBeenCalledWith('/login?error=oauth_failed&returnUrl=%2F', { replace: true });
  });

  it('discards a late session response after the callback unmounts', async () => {
    let resolve!: (result: unknown) => void;
    mocks.getSession.mockReturnValue(new Promise(result => { resolve = result; }));
    await render();
    await act(async () => root.render(<p>Another page</p>));
    await act(async () => resolve({ data: { session }, error: null }));
    expect(mocks.unsubscribe).toHaveBeenCalledOnce();
    expect(mocks.navigate).not.toHaveBeenCalled();
  });
});

describe('an emailed link opened in a new tab', () => {
  it.each([['/capture?car=x', '/capture?car=x'], ['https://other.example/', '/'], ['//other.example/', '/']])('goes to %s as %s', async (asked, went) => {
    window.history.replaceState({}, '', '/auth/callback?returnUrl=' + encodeURIComponent(asked));
    await render();
    expect(mocks.navigate).toHaveBeenCalledWith(went, { replace: true });
  });
});
