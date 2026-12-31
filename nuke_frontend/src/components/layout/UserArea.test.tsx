// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { expect, it, vi } from 'vitest';
import { AppHeader } from './AppHeader';
import DiscoverHeader from './DiscoverHeader';

const guest = vi.hoisted(() => {
  let finish!: () => void;
  const wait = new Promise<void>(resolve => { finish = resolve; });
  return { signedIn: false, requested: vi.fn(), wait, finish };
});
vi.mock('./UserDropdown', async original => {
  guest.requested();
  await guest.wait;
  return original();
});
vi.mock('./hooks/useSession', () => ({
  useSession: () => ({ session: guest.signedIn ? { user: { id: 'reader' } } : null }),
}));
vi.mock('./hooks/useHeaderHeight', () => ({ useHeaderHeight: vi.fn() }));
vi.mock('./hooks/useNotificationBadge', () => ({ useNotificationBadge: () => 3 }));
vi.mock('../../hooks/useAdminAccess', () => ({ useAdminAccess: () => ({ isAdmin: false }) }));
vi.mock('../../branding/BrandingContext', () => ({ useBranding: () => ({}) }));
vi.mock('../../contexts/ThemeContext', () => ({ useOptionalTheme: () => null, useTheme: () => ({ theme: 'dark' }) }));
vi.mock('../../lib/supabase', () => ({ supabase: {} }));
vi.mock('../HeaderSearchLauncher', () => ({ default: () => null }));
vi.mock('../UploadIndicatorLauncher', () => ({ default: () => null }));
vi.mock('./ActivityLauncher', () => ({ default: () => null }));

it('keeps the account menu out of both guest headers and respects dismissal during a slow first load', async () => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true);
  const host = document.createElement('div');
  const root = createRoot(host);
  const onOpen = vi.fn();
  const render = (Header: typeof AppHeader) => act(async () => {
    root.render(<MemoryRouter><Header onOpenNotifications={onOpen} /></MemoryRouter>);
  });
  const click = (selector: string) => act(async () => host.querySelector<HTMLElement>(selector)!.click());
  try {
    for (const Header of [AppHeader, DiscoverHeader]) {
      await render(Header);
      expect(host.querySelector('a[href="/login"]')?.textContent).toBe('Sign in');
    }
    expect(guest.requested).not.toHaveBeenCalled();
    guest.signedIn = true;
    await render(DiscoverHeader);
    await vi.waitFor(() => expect(guest.requested).toHaveBeenCalledOnce());
    await click('.user-area');
    expect(host.querySelector('.user-dropdown')?.textContent).toContain('Cancel');
    await click('.user-dropdown button');
    await act(async () => { guest.finish(); await vi.dynamicImportSettled(); });
    expect(host.querySelector('.user-dropdown')).toBeNull();
    for (const Header of [DiscoverHeader, AppHeader]) {
      await render(Header);
      await click('.user-area');
      expect(host.querySelector('.user-dropdown-signout')?.textContent).toContain('Sign Out');
      expect(host.querySelector('.user-dropdown')?.textContent).not.toContain('Admin');
      await act(async () => host.querySelector<HTMLElement>('.user-dropdown-badge')!.click());
      expect(host.querySelector('.user-dropdown')).toBeNull();
    }
    expect(onOpen).toHaveBeenCalledTimes(2);
  } finally {
    guest.finish();
    await act(async () => root.unmount());
    vi.unstubAllGlobals();
  }
});
