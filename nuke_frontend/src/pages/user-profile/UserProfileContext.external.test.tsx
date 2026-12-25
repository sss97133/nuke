// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot } from 'react-dom/client';
import { MemoryRouter, Route, Routes } from 'react-router-dom';
import { expect, it, vi } from 'vitest';

const fixture = vi.hoisted(() => ({ finish: (_: any) => {} }));
const data = (reads_pending: string[]) => ({
  profile: { id: 'external-member', username: 'fixture' }, stats: { total_listings: 0 },
  listings: [], bids: [], comments: [], auction_wins: [], reads_failed: [], reads_pending,
});
vi.mock('../../lib/supabase', () => ({ supabase: { auth: {
  getSession: async () => ({ data: { session: null } }),
  onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }),
} } }));
vi.mock('../../hooks/useAdminAccess', () => ({ useAdminAccess: () => ({ isAdmin: false }) }));
vi.mock('../../services/profileService', () => ({ ProfileService: {} }));
vi.mock('../../services/personalPhotoLibraryService', () => ({ PersonalPhotoLibraryService: {} }));
vi.mock('../../services/profileStatsService', () => ({
  getUserProfileData: vi.fn(),
  getPublicProfileByExternalIdentity: (_id: string, onPartial?: (d: any) => void) => {
    onPartial?.(data(['comments']));
    return new Promise(resolve => { fixture.finish = resolve; });
  },
}));
import { UserProfileProvider, useUserProfile } from './UserProfileContext';

const Probe = () => {
  const { loading, profile, comprehensiveData } = useUserProfile();
  return <p>{loading ? 'blank' : `${profile?.username} waiting on ${comprehensiveData?.reads_pending?.join() || 'nothing'}`}</p>;
};

it('shows an unclaimed member while a slow read is still running', async () => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
  const host = document.createElement('div');
  const root = createRoot(host);
  await act(async () => { root.render(
    <MemoryRouter initialEntries={['/profile/external/member']}><Routes>
      <Route path="/profile/external/:externalIdentityId" element={<UserProfileProvider><Probe /></UserProfileProvider>} />
    </Routes></MemoryRouter>); });
  expect(host.textContent).toBe('fixture waiting on comments');
  await act(async () => { fixture.finish(data([])); });
  expect(host.textContent).toBe('fixture waiting on nothing');
  await act(async () => { root.unmount(); });
});
