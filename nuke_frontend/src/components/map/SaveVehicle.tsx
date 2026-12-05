import { type QueryFilters, useMutation, useQueryClient } from '@tanstack/react-query';
import { Link, useLocation } from 'react-router-dom';
import { useAuth } from '../../hooks/useAuth';
import { favoriteKey, setVehicleFavorites } from '../../services/vehicleFavorites';

export function SaveVehicle({ id, title, saved }: { id: string; title: string; saved?: boolean }) {
  const { user, loading } = useAuth();
  const location = useLocation();
  const client = useQueryClient();
  const write = useMutation({
    mutationFn: async (desired: boolean) => {
      if (!user) throw new Error('Sign in to save a vehicle.');
      const { data, error } = await setVehicleFavorites(user.id, [id], desired);
      if (error || !data?.some((row) => row.vehicle_id === id)) throw new Error('Could not update the save.');
    },
    onSuccess: async (_, desired) => {
      const membership: QueryFilters = {
        queryKey: [...favoriteKey(user?.id), 'membership'],
        predicate: (query) => Array.isArray(query.queryKey[3]) && query.queryKey[3].includes(id),
      };
      await client.cancelQueries(membership);
      client.setQueriesData<string[]>(
        membership,
        (previous) =>
          previous && (desired ? [...new Set([...previous, id])] : previous.filter((value) => value !== id)),
      );
      await client.invalidateQueries({ queryKey: [...favoriteKey(user?.id), 'page'] });
    },
  });
  if (!loading && !user) {
    const url = location.pathname + location.search;
    return (
      <Link
        className='lm-save'
        aria-label={'Sign in to save ' + title}
        to={'/login?returnUrl=' + encodeURIComponent(url)}
      >
        Save
      </Link>
    );
  }
  return (
    <div>
      <button
        className='lm-save'
        aria-label={(saved ? 'Unsave ' : 'Save ') + title}
        aria-pressed={saved === true}
        disabled={loading || saved === undefined || write.isPending}
        onClick={() => write.mutate(!saved)}
      >
        {write.isPending ? 'Updating…' : saved ? 'Saved' : 'Save'}
      </button>
      {write.isError && <p role='alert'>Couldn’t update this save. Try again.</p>}
    </div>
  );
}
