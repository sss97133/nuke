import { MarbleMark } from '../common/MarbleMark';
import { useRef, useState, useEffect } from 'react';
import { useLocation } from 'react-router-dom';
import { Bookmark, Menu, Search, X } from 'lucide-react';
import { PrefetchLink } from '../PrefetchLink';
import { useHeaderHeight } from './hooks/useHeaderHeight';
import { useSession } from './hooks/useSession';
import { useNotificationBadge } from './hooks/useNotificationBadge';
import { useAdminAccess } from '../../hooks/useAdminAccess';
import HeaderSearch from '../HeaderSearchLauncher';
import { UserArea, UserMenu } from './UserArea';
import { useBranding } from '../../branding/BrandingContext';
import { useOptionalTheme } from '../../contexts/ThemeContext';
import GlobalUploadIndicator from '../UploadIndicatorLauncher';
import ActivityLauncher from './ActivityLauncher';
import { DISCOVERY_LINKS, MORE_LINKS, SIGNED_IN_NAV_LINKS } from './headerNavigation';

export default function DiscoverHeader({ onOpenNotifications }: { onOpenNotifications: () => void }) {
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
    if (!panel) return;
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
  }, [panel]);

  // Global Cmd+K — focus the command input
  useEffect(() => {
    const handler = (e: KeyboardEvent) => {
      if ((e.metaKey || e.ctrlKey) && e.key === 'k') {
        if (document.querySelector('dialog[open]')) return;
        e.preventDefault();
        setPanel('search');
        headerRef.current?.querySelector('input')?.focus();
      }
    };
    document.addEventListener('keydown', handler);
    return () => document.removeEventListener('keydown', handler);
  }, []);

  const book = new URLSearchParams(location.search).get('tab') === 'notebook';
  return (
    <div className="discover-bar" ref={headerRef} onKeyDown={e => {
      if (e.key !== 'Escape' || !panel) return;
      (panel === 'menu' ? menuButton : searchButton).current?.focus();
      setPanel(null);
    }}>
      <div className="discover-width discover-bar-row">
        <PrefetchLink className="discover-mark" to="/" aria-label={(brand?.name || 'Nuke') + ' home'}
          onClick={() => window.scrollTo(0, 0)}>{brand?.name || <MarbleMark size={34} />}</PrefetchLink>
        <nav aria-label="Main navigation">
          {DISCOVERY_LINKS.map(({ label, to }) => <PrefetchLink key={to} to={to}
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
          {[...DISCOVERY_LINKS, { label: 'Parts cars & projects', to: '/?tab=projects' }, ...MORE_LINKS, ...(session ? SIGNED_IN_NAV_LINKS : [{ label: 'Sign in', to: '/login' }]),
            { label: 'Add a vehicle', to: '/vehicle/add' }].map(({ label, to }) =>
            <PrefetchLink key={to} to={to}>{label}</PrefetchLink>)}
          {themeCtx && <button type="button" onClick={themeCtx.toggleTheme}>Use {themeCtx.theme === 'dark' ? 'light' : 'dark'} theme</button>}
        </nav>}
      </div>
      {panel === 'search' && <div className="discover-width discover-search"><HeaderSearch /></div>}
      {session && <UserMenu isOpen={showUserDropdown} onClose={() => setShowUserDropdown(false)}
        session={session} isAdmin={isAdmin} unreadCount={unreadCount} onOpenNotifications={onOpenNotifications} />}
    </div>
  );
}
