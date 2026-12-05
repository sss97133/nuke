import { useQuery } from '@tanstack/react-query';
import { useAuth } from './useAuth';
import { favoriteKey, readFavoriteIds } from '../services/vehicleFavorites';

export function useSavedVehiclesOnPage(ids: string[]) {
  const { user } = useAuth();
  return useQuery({
    queryKey: [...favoriteKey(user?.id), 'membership', ids],
    enabled: !!user && ids.length > 0,
    queryFn: ({ signal }) => readFavoriteIds(user!.id, ids, signal),
    staleTime: 30_000,
  });
}
