import React, { useEffect, useState } from 'react';
import { useLocation } from 'react-router-dom';
import { Home, Layers, Plus, Images, UserRound } from 'lucide-react';
import { PrefetchLink } from '../PrefetchLink';
import { supabase } from '../../lib/supabase';
import { toolActive, toolsFor } from '../../tools/registry';

export const MobileBottomNav: React.FC = () => {
  const location = useLocation();
  const [inboxCount, setInboxCount] = useState(0);

  // Photos not yet on a vehicle, for the Photos badge
  useEffect(() => {
    let cancelled = false;
    const fetchCount = async () => {
      try {
        // The badge prints the number up to 999 and "999+" above, so it never needs an exact count.
        // my_unorganized_photo_count counts the signed-in user's own rows and stops at 1,000; the old
        // count=exact read fetched every unorganized row from the heap (5.5 s cold for 10k photos).
        const { data: { user } } = await supabase.auth.getUser();
        if (!user) return;
        const { data: count } = await supabase.rpc('my_unorganized_photo_count');
        if (!cancelled && typeof count === 'number') setInboxCount(count);
      } catch { /* ignore */ }
    };
    fetchCount();
    return () => { cancelled = true; };
  }, [location.pathname]); // refresh on nav

  const icons = { home: Home, stacks: Layers, capture: Plus, photos: Images, profile: UserRound };
  const items = toolsFor('mobile').map((tool) => ({
    tool,
    icon: icons[tool.id as keyof typeof icons],
    active: toolActive(tool, location.pathname, location.search),
    badge: tool.id === 'photos' ? inboxCount : 0,
  }));

  return (
    <nav className="mobile-bottom-nav" aria-label="Primary">
      {items.map(({ tool, icon: Icon, active, badge }) => (
        <PrefetchLink
          key={tool.id}
          to={tool.to || '/'}
          aria-label={tool.label}
          aria-current={active ? 'page' : undefined}
          className={`mobile-bottom-nav-item${active ? ' active' : ''}${tool.id === 'capture' ? ' mobile-bottom-nav-item--capture' : ''}`}
        >
          <Icon aria-hidden="true" size={21} strokeWidth={active ? 2.3 : 1.8} />
          <small>{tool.label}</small>
          {badge > 0 && (
            <span className="mobile-bottom-nav-badge">{badge > 999 ? '999+' : badge}</span>
          )}
        </PrefetchLink>
      ))}
    </nav>
  );
};
