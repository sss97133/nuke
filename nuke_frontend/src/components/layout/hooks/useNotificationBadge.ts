import { useState, useEffect } from 'react';
import { supabase } from '../../../lib/supabase';
import { useComeBack } from '../../../hooks/useComeBack';

export function useNotificationBadge(userId: string | undefined) {
  const [unreadCount, setUnreadCount] = useState(0);

  useEffect(() => {
    if (!userId) { setUnreadCount(0); return; }

    // Defer initial load to avoid blocking first paint
    const timer = setTimeout(() => loadCount(userId), 100);
    return () => clearTimeout(timer);
  }, [userId]);
  useComeBack(() => { if (userId) void loadCount(userId); }, Boolean(userId));

  const loadCount = async (uid: string) => {
    try {
      const { data, error } = await supabase.rpc('get_unread_notification_count', { p_user_id: uid });
      if (error) throw error;
      setUnreadCount(data || 0);
    } catch {
      setUnreadCount(0);
    }
  };

  return unreadCount;
}
