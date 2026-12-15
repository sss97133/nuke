import React, { useRef, useState, useEffect } from 'react';
import { Link, useLocation } from 'react-router-dom';
import { Bookmark, Menu, Search, X } from 'lucide-react';
import { PrefetchLink } from '../PrefetchLink';
import { useHeaderHeight } from './hooks/useHeaderHeight';
import { useSession } from './hooks/useSession';
import { useNotificationBadge } from './hooks/useNotificationBadge';
import { useAdminAccess } from '../../hooks/useAdminAccess';
import HeaderSearch from '../HeaderSearchLauncher';
import { UserArea } from './UserArea';
import { UserDropdown } from './UserDropdown';
import { useBranding } from '../../branding/BrandingContext';
import { useOptionalTheme } from '../../contexts/ThemeContext';
import GlobalUploadIndicator from '../UploadIndicatorLauncher';
import ActivityLauncher from './ActivityLauncher';
import './AppHeader.css';

interface AppHeaderProps {
  discovery?: boolean;
  onOpenNotifications: () => void;
}

const NAV_LINKS = [
  { label: 'Market', to: '/?tab=market' },
  { label: 'Feed', to: '/?tab=feed' },
  { label: 'Search', to: '/search' },
  { label: 'Garage', to: '/?tab=garage' },
  { label: 'Journal', to: '/journal' },
  { label: 'Stacks', to: '/stacks' },
];
// Signed-in only: the work console (signature queue and the viewer's jobs).
const SIGNED_IN_NAV_LINKS = [{ label: 'Work', to: '/work' }, { label: 'Messages', to: '/messages' }];

/**
 * AppHeader — One row, four zones, 42px including its separator.
 *
 * [NUKE wordmark]  [nav links]  [command input (1fr)]  [upload + user]
 */
export const AppHeader: React.FC<AppHeaderProps> = ({
  discovery = false,
  onOpenNotifications,
}) => {
  const headerRef = useRef<HTMLDivElement>(null);
  useHeaderHeight(headerRef);

  const { session, userProfile } = useSession();
  const userId = session?.user?.id;
  const unreadCount = useNotificationBadge(userId);
  const { isAdmin } = useAdminAccess();
  const { brand } = useBranding();
  const themeCtx = useOptionalTheme();
  const location = useLocation();

  const [showUserDropdown, setShowUserDropdown] = useState(false);
  const [panel, setPanel] = useState<'search' | 'menu' | null>(null);
  const searchButton = useRef<HTMLButtonElement>(null);
  const menuButton = useRef<HTMLButtonElement>(null);
  useEffect(() => { setPanel(null); }, [location]);
  useEffect(() => {
    if (!discovery || !panel) return;
    const dismiss = (event: Event) => {
      if (!headerRef.current?.contains(event.target as Node)) setPanel(null);
    };
    if (panel === 'search') headerRef.current?.querySelector('input')?.focus();
    document.addEventListener('pointerdown', dismiss);
    document.addEventListener('focusin', dismiss);
    return () => {
      document.removeEventListener('pointerdown', dismiss);
      document.removeEventListener('focusin', dismiss);
    };
  }, [discovery, panel]);

  // Global Cmd+K — focus the command input
  useEffect(() => {
    const handler = (e: KeyboardEvent) => {
      if ((e.metaKey || e.ctrlKey) && e.key === 'k') {
        if (document.querySelector('dialog[open]')) return;
        e.preventDefault();
        if (discovery) {
          setPanel('search');
          headerRef.current?.querySelector('input')?.focus();
          return;
        }
        document.dispatchEvent(new CustomEvent('nuke:focus-command'));
      }
    };
    document.addEventListener('keydown', handler);
    return () => document.removeEventListener('keydown', handler);
  }, [discovery]);

  const isActive = (to: string) => {
    if (to.includes('?tab=')) {
      const tab = new URLSearchParams(to.split('?')[1]).get('tab');
      const requestedTab = new URLSearchParams(location.search).get('tab');
      const currentTab = requestedTab === 'feed' || requestedTab === 'garage' ? requestedTab : 'market';
      return location.pathname === '/' && currentTab === tab;
    }
    return location.pathname.startsWith(to);
  };

  if (discovery) {
    const book = new URLSearchParams(location.search).get('tab') === 'notebook';
    const links = [{ label: 'Discover', to: '/' }, NAV_LINKS[0], { label: 'Map', to: '/map' }, NAV_LINKS[1], NAV_LINKS[3]];
    return (
      <div className="discover-bar" ref={headerRef} onKeyDown={e => {
        if (e.key !== 'Escape' || !panel) return;
        (panel === 'menu' ? menuButton : searchButton).current?.focus();
        setPanel(null);
      }}>
        <div className="discover-width discover-bar-row">
          <PrefetchLink className="discover-mark" to="/" aria-label={(brand?.name || 'Nuke') + ' home'}
            onClick={() => window.scrollTo(0, 0)}>{brand?.name || 'NUKE'}</PrefetchLink>
          <nav aria-label="Main navigation">
            {links.map(({ label, to }) => <PrefetchLink key={to} to={to}
              aria-current={to === '/' && !book ? 'page' : undefined}>{label}</PrefetchLink>)}
          </nav>
          <button type="button" ref={searchButton} aria-expanded={panel === 'search'}
            aria-label="Search" title="Search (⌘ K)" onClick={() => setPanel(panel === 'search' ? null : 'search')}>
            {panel === 'search' ? <X /> : <Search />}
          </button>
          <PrefetchLink to="/?tab=notebook" aria-label="Notebook" className="discover-book-link" aria-current={book ? 'page' : undefined}>
            <Bookmark fill={book ? 'currentColor' : 'none'} /><span>Notebook</span>
          </PrefetchLink>
          <GlobalUploadIndicator />
          {session ? <>
            <ActivityLauncher userId={userId} onOpenNotifications={onOpenNotifications} />
            <UserArea session={session} userProfile={userProfile} unreadCount={unreadCount} onClick={() => setShowUserDropdown(true)} />
          </> : <PrefetchLink className="discover-login" to="/login">Sign in</PrefetchLink>}
          <button type="button" ref={menuButton} aria-label="Menu" aria-expanded={panel === 'menu'}
            onClick={() => setPanel(panel === 'menu' ? null : 'menu')}>{panel === 'menu' ? <X /> : <Menu />}</button>
          {panel === 'menu' && <nav aria-label="All sections" className="discover-menu">
            {[...links, ...NAV_LINKS.slice(4), ...(session ? SIGNED_IN_NAV_LINKS : [{ label: 'Sign in', to: '/login' }]),
              { label: 'Add a vehicle', to: '/vehicle/add' }].map(({ label, to }) =>
              <PrefetchLink key={to} to={to}>{label}</PrefetchLink>)}
            {themeCtx && <button type="button" onClick={themeCtx.toggleTheme}>Use {themeCtx.theme === 'dark' ? 'light' : 'dark'} theme</button>}
          </nav>}
        </div>
        {panel === 'search' && <div className="discover-width discover-search"><HeaderSearch /></div>}
        {session && <UserDropdown isOpen={showUserDropdown} onClose={() => setShowUserDropdown(false)}
          session={session} isAdmin={isAdmin} unreadCount={unreadCount} onOpenNotifications={onOpenNotifications} />}
      </div>
    );
  }
  return (
    <div className="header-wrapper" ref={headerRef}>
      <div className="header">
        {/* Zone 1: Identity — wears the active brand if one is projected onto
            the shell, otherwise the Nuke wordmark. */}
        <Link
          to="/"
          className="header-wordmark"
          aria-label={brand ? `${brand.name} — home` : 'Nuke — home'}
          title={brand ? 'Powered by Nuke' : undefined}
        >
          {brand ? brand.name : 'NUKE'}
        </Link>

        {/* Zone 2: Navigation — hover-prefetch per McMaster benchmark */}
        <nav className="header-nav" aria-label="Main navigation">
          {(session ? [...NAV_LINKS, ...SIGNED_IN_NAV_LINKS] : NAV_LINKS).map(({ label, to }) => (
            <PrefetchLink
              key={to}
              to={to}
              className={`header-nav-link${isActive(to) ? ' active' : ''}`}
              aria-current={isActive(to) ? 'page' : undefined}
            >
              {label}
            </PrefetchLink>
          ))}
        </nav>

        {/* Zone 3: Command Input */}
        <div className="header-command">
          <HeaderSearch />
        </div>

        {/* Zone 4: Session */}
        <div className="header-session">
          {themeCtx && (
            <button
              type="button"
              className="header-theme-btn"
              onClick={themeCtx.toggleTheme}
              title={`Theme: ${themeCtx.theme.toUpperCase()} (${themeCtx.preference === 'auto' ? 'Auto' : 'Manual'}) — click to switch to ${themeCtx.theme === 'dark' ? 'Day (Light)' : 'Night (Dark)'}`}
              aria-label={`Switch to ${themeCtx.theme === 'dark' ? 'light' : 'dark'} theme`}
            >
              {themeCtx.theme === 'dark' ? 'DAY' : 'NIGHT'}
            </button>
          )}
          <GlobalUploadIndicator />
          {session && <ActivityLauncher userId={userId} onOpenNotifications={onOpenNotifications} />}
          {session ? (
            <UserArea
              session={session}
              userProfile={userProfile}
              unreadCount={unreadCount}
              onClick={() => setShowUserDropdown(true)}
            />
          ) : (
            <Link to="/login" className="header-login-btn">Sign in</Link>
          )}
        </div>
      </div>

      {/* User dropdown (shared) */}
      {session && (
        <UserDropdown
          isOpen={showUserDropdown}
          onClose={() => setShowUserDropdown(false)}
          session={session}
          isAdmin={isAdmin}
          unreadCount={unreadCount}
          onOpenNotifications={onOpenNotifications}
        />
      )}
    </div>
  );
};
