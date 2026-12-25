// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { BrowserRouter } from 'react-router-dom';
import ResetPassword from './ResetPassword';

// The whole sign-in module is a stand-in, so nothing here reaches the network.
const auth = vi.hoisted(() => ({
  getSession: vi.fn(), onAuthStateChange: vi.fn(), updateUser: vi.fn(), signOut: vi.fn(), unsubscribe: vi.fn(),
}));
vi.mock('../lib/supabase', () => ({ supabase: { auth } }));

const session = { user: { id: 'person' } };
const address = (suffix: string) => window.history.replaceState(null, '', '/reset-password' + suffix);
let root: Root, container: HTMLDivElement;
let authEvent: (event: string, session: unknown) => void;

beforeEach(() => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
  vi.clearAllMocks();
  auth.getSession.mockResolvedValue({ data: { session }, error: null });
  auth.updateUser.mockResolvedValue({ data: { user: session.user }, error: null });
  auth.onAuthStateChange.mockImplementation(listener => {
    authEvent = listener;
    return { data: { subscription: { unsubscribe: auth.unsubscribe } } };
  });
  container = document.createElement('div');
  document.body.appendChild(container);
  root = createRoot(container);
});
afterEach(async () => { await act(async () => root.unmount()); container.remove(); });

const open = (suffix = '') => act(async () => {
  address(suffix);
  root.render(<BrowserRouter><ResetPassword /></BrowserRouter>);
});
const text = () => container.textContent || '';
const form = () => container.querySelector('form');
const type = (id: string, value: string) => act(async () => {
  const input = container.querySelector<HTMLInputElement>('#' + id)!;
  Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value')!.set!.call(input, value);
  input.dispatchEvent(new Event('input', { bubbles: true }));
});
const save = async (password: string, again = password) => {
  await type('new-password', password);
  await type('confirm-password', again);
  await act(async () => { form()!.dispatchEvent(new Event('submit', { bubbles: true, cancelable: true })); });
};

describe('a good link', () => {
  it.each(['#access_token=a&refresh_token=b&type=recovery', '?code=a'])('opens the form once it has been read: %s', async suffix => {
    auth.getSession.mockImplementation(async () => {
      address('');
      return { data: { session }, error: null };
    });
    await open(suffix);
    expect(form()).not.toBeNull();
  });

  it('opens the form when it was read before the page was up', async () => {
    await open();
    expect(form()).not.toBeNull();
  });

  it('decides nothing before it has been read, then follows the recovery event', async () => {
    auth.getSession.mockReturnValue(new Promise(() => {}));
    await open('#access_token=a&refresh_token=b&type=recovery');
    expect(form()).toBeNull();
    expect(text()).toContain('Checking your link.');
    address('');
    await act(async () => authEvent('PASSWORD_RECOVERY', session));
    expect(form()).not.toBeNull();
  });
});

describe('a link that no longer works', () => {
  it.each(['#error=access_denied&error_code=otp_expired', '?error=access_denied&error_code=otp_expired', '#access_token=old&type=recovery', '?code=old'])(
    'never changes the password of whoever was already signed in: %s', async suffix => {
      await open(suffix);
      expect(form()).toBeNull();
      expect(text()).toContain('This link no longer works');
      expect(container.querySelector('a[href="/login"]')).not.toBeNull();
    });

  it('says so when nobody is signed in, or the session cannot be read', async () => {
    auth.getSession.mockResolvedValueOnce({ data: { session: null }, error: null });
    await open();
    expect(text()).toContain('This link no longer works');
    await act(async () => root.unmount());
    root = createRoot(container);
    auth.getSession.mockRejectedValueOnce(new Error('storage'));
    await open();
    expect(text()).toContain('This link no longer works');
  });

  it('sends someone from the app back to the app for a new one', async () => {
    await open('?from=app#error=access_denied&error_code=otp_expired');
    expect(text()).toContain('go back to the app and choose “Forgot password?” again');
    expect(container.querySelector('a[href="/login"]')).toBeNull();
  });
});

describe('saving', () => {
  it('tells someone from the app to go back to it', async () => {
    await open('?from=app');
    await save('a new password');
    expect(auth.updateUser).toHaveBeenCalledWith({ password: 'a new password' });
    expect(text()).toContain('Your new password is saved');
    expect(text()).toContain('Go back to the app and sign in with it.');
    expect(auth.signOut).not.toHaveBeenCalled();
  });

  it('keeps someone from the site signed in', async () => {
    await open();
    await save('a new password');
    expect(text()).toContain("You're signed in here.");
    expect(text()).not.toContain('Go back to the app');
    expect(auth.signOut).not.toHaveBeenCalled();
  });

  it.each([['short', 'short', 'at least 6 characters'], ['a new password', 'another one', 'do not match']])(
    'checks what was typed first: %s, %s', async (password, again, sentence) => {
      await open();
      await save(password, again);
      expect(text()).toContain(sentence);
      expect(auth.updateUser).not.toHaveBeenCalled();
    });

  it.each([['same_password', 'That is already your password.'], ['weak_password', 'too easy to guess'], ['unexpected_failure', "Your new password wasn't saved."]])(
    'explains a refusal in plain words: %s', async (code, sentence) => {
      auth.updateUser.mockResolvedValue({ data: { user: null }, error: { name: 'AuthApiError', code, message: 'raw server text' } });
      await open();
      await save('a new password');
      expect(form()).not.toBeNull();
      expect(text()).toContain(sentence);
      expect(text()).not.toContain('raw server text');
    });

  it('says the link no longer works when the session ran out while typing', async () => {
    auth.updateUser.mockResolvedValue({ data: { user: null }, error: { name: 'AuthSessionMissingError' } });
    await open();
    await save('a new password');
    expect(form()).toBeNull();
    expect(text()).toContain('This link no longer works');
  });
});
