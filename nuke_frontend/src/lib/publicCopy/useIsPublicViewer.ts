import { useAdminAccess } from '../../hooks/useAdminAccess';

/**
 * True for every viewer who is not an active admin (anonymous visitors and signed-in non-admins).
 * While the admin check resolves the answer is true, so the public view is the default and the
 * operational view never flashes for a visitor.
 */
export function useIsPublicViewer(): boolean {
  const { isAdmin, loading } = useAdminAccess();
  return loading || !isAdmin;
}
