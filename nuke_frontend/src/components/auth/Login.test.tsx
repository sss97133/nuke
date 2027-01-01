// @vitest-environment jsdom
import { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import Login from './Login';

const auth = vi.hoisted(() => ({ signInWithOAuth: vi.fn(), signInWithOtp: vi.fn() }));
vi.mock('../../lib/supabase', () => ({ supabase: { auth } }));
vi.mock('./ForgotPasswordForm', () => ({ default: () => <p>Password recovery</p> }));

let host: HTMLDivElement, root: Root;
beforeEach(() => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true);
  auth.signInWithOAuth.mockReset().mockResolvedValue({ error: null });
  sessionStorage.clear();
  host = document.createElement('div'); document.body.append(host); root = createRoot(host);
});
afterEach(async () => { await act(async () => root.unmount()); host.remove(); vi.unstubAllGlobals(); });

async function render(path = '/login') {
  await act(async () => root.render(<MemoryRouter initialEntries={[path]}><Login /></MemoryRouter>));
}
function button(label: string) {
  return Array.from(host.querySelectorAll('button')).find(el => el.textContent === label)!;
}

describe('Facebook account sign-in', () => {
  it('offers Facebook first and resumes the requested Nuke page through the existing callback', async () => {
    const returnUrl = '/vehicle/example?tab=history';
    const loginUrl = '/login?returnUrl=' + encodeURIComponent(returnUrl);
    await render(loginUrl);
    expect(Array.from(host.querySelectorAll('button')).filter(el => el.textContent?.startsWith('Continue with'))[0].textContent)
      .toBe('Continue with Facebook');
    await act(async () => button('Continue with Facebook').click());
    expect(auth.signInWithOAuth).toHaveBeenCalledWith({
      provider: 'facebook', options: { redirectTo: window.location.origin + '/auth/callback', scopes: 'email' },
    });
    expect(sessionStorage.getItem('login_return_url')).toBe(returnUrl);
    expect(sessionStorage.getItem('login_retry_url')).toBe(loginUrl);
  });

  it.each(['https://other.example/', '//other.example/', '/\\other.example/', '/\n/other.example/'])(
    'does not carry an external or ambiguous return target into sign-in: %s', async returnUrl => {
      await render('/login?returnUrl=' + encodeURIComponent(returnUrl));
      await act(async () => button('Continue with Facebook').click());
      expect(sessionStorage.getItem('login_return_url')).toBe('/');
    },
  );

  it('supports the existing redirect parameter', async () => {
    await render('/login?redirect=%2Fprofile');
    await act(async () => button('Continue with Facebook').click());
    expect(sessionStorage.getItem('login_return_url')).toBe('/profile');
  });

  it('lets the user retry a failed Facebook authorization request', async () => {
    auth.signInWithOAuth.mockResolvedValueOnce({ error: new Error('Facebook sign-in is unavailable') });
    await render();
    await act(async () => button('Continue with Facebook').click());
    expect(host.querySelector('[role="alert"]')?.textContent).toBe('Facebook sign-in is unavailable');
    expect(button('Continue with Facebook').disabled).toBe(false);
    await act(async () => button('Continue with Facebook').click());
    expect(auth.signInWithOAuth).toHaveBeenCalledTimes(2);
  });

  it('keeps the existing Apple-only Accounting invitation flow', async () => {
    const path = '/login?returnUrl=%2Faccounting&provider=apple';
    await render(path);
    expect(button('Continue with Facebook')).toBeUndefined();
    await act(async () => button('Continue with Apple').click());
    expect(auth.signInWithOAuth).toHaveBeenCalledWith({
      provider: 'apple', options: { redirectTo: window.location.origin + '/auth/callback' },
    });
    expect(sessionStorage.getItem('login_return_url')).toBe('/accounting');
    expect(sessionStorage.getItem('login_retry_url')).toBe(path);
  });

  it('explains a cancelled callback without exposing provider error text', async () => {
    await render('/login?error=oauth_failed&returnUrl=%2Fprofile');
    expect(host.querySelector('[role="alert"]')?.textContent).toBe('Sign-in was not completed. Please try again.');
  });
});

describe('emailed link', () => {
  it('carries the requested page in the link itself, since the mail opens in a new tab', async () => {
    auth.signInWithOtp.mockReset().mockResolvedValue({ error: null });
    await render('/login?returnUrl=' + encodeURIComponent('/capture?car=x'));
    await act(async () => button('Email me a sign-in link').click());
    expect(auth.signInWithOtp).not.toHaveBeenCalled();
    const input = host.querySelector<HTMLInputElement>('input[type="email"]')!;
    await act(async () => { Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value')!.set!.call(input, 'a@example.com'); input.dispatchEvent(new Event('input', { bubbles: true })); });
    await act(async () => button('Email me a sign-in link').click());
    expect(auth.signInWithOtp).toHaveBeenCalledWith({ email: 'a@example.com', options: { shouldCreateUser: true, emailRedirectTo: window.location.origin + '/auth/callback?returnUrl=%2Fcapture%3Fcar%3Dx' } });
    expect(host.textContent).toContain('Check your email');
  });
});
