import { useState } from 'react';
import { useInfiniteQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { Link, useLocation, useSearchParams } from 'react-router-dom';
import { useAuth } from '../../hooks/useAuth';
import { VehicleIdentity } from '../common/MakeIdentity';
import {
  editSavedVehicle,
  favoriteKey,
  readSavedPage,
  type SavedCursor,
  type SavedPool,
  type SavedRow,
} from '../../services/vehicleFavorites';
import { FavoriteMarkets } from './FavoriteMarkets';
import { SaveVehicle } from './SaveVehicle';
import { useSavedVehiclesOnPage } from '../../hooks/useSavedVehiclesOnPage';
import { platformName } from './oneMapService';
import './map-listings.css';

function DetailsEditor({ userId, row, close }: { userId: string; row: SavedRow; close: () => void }) {
  const [original] = useState(row);
  const [notes, setNotes] = useState(row.notes ?? '');
  const [collection, setCollection] = useState(row.collection_name ?? '');
  const client = useQueryClient();
  const write = useMutation({
    mutationFn: () => editSavedVehicle(userId, original, notes, collection),
    onSuccess: async () => {
      await client.invalidateQueries({ queryKey: favoriteKey(userId) });
      close();
    },
    onError: () => {
      void client.invalidateQueries({ queryKey: favoriteKey(userId) });
    },
  });
  return (
    <form
      className='lm-favorite-editor'
      onSubmit={(e) => {
        e.preventDefault();
        write.mutate();
      }}
    >
      <label>
        Collection<input value={collection} onChange={(e) => setCollection(e.target.value)} />
      </label>
      <label>
        Notes and plans<textarea rows={3} value={notes} onChange={(e) => setNotes(e.target.value)} />
      </label>
      <div>
        <button disabled={write.isPending} type='submit'>
          {write.isPending ? 'Saving…' : 'Save details'}
        </button>
        <button type='button' disabled={write.isPending} onClick={close}>Close</button>
      </div>
      {write.isError && (
        <p role='alert'>
          {write.error instanceof Error ? write.error.message : 'Couldn’t save these details. Try again.'}
        </p>
      )}
    </form>
  );
}

function SavedCard(
  { row, pool, userId, saved }: { row: SavedRow; pool: SavedPool; userId: string; saved?: boolean },
) {
  const v = row.vehicles;
  const title = [v.year, v.make, v.model].filter(Boolean).join(' ') || 'Vehicle';
  const [editing, setEditing] = useState(false);
  const [photoFailed, setPhotoFailed] = useState(false);
  const image = v.primary_image_url;
  return (
    <article className='lm-vehicle'>
      <Link to={'/vehicle/' + v.id} className='lm-photo' aria-label={'Open ' + title}>
        {image && /^https?:\/\//i.test(image) && !photoFailed
          ? (
            <img
              src={image}
              alt={title}
              width='320'
              height='216'
              decoding='async'
              loading='lazy'
              onError={() => setPhotoFailed(true)}
            />
          )
          : <span>Photo unavailable</span>}
      </Link>
      <Link className='lm-title' to={'/vehicle/' + v.id}>
        <VehicleIdentity make={v.make ?? ''} model={v.model ?? ''} year={v.year} compact scale='text' />
      </Link>
      <p className='lm-place'>{[v.city, v.state].filter(Boolean).join(', ')}</p>
      {pool === 'discoveries' && row.source_url && /^https?:\/\//i.test(row.source_url) &&
        (
          <a className='lm-source' href={row.source_url} target='_blank' rel='noreferrer'>
            {platformName(row.source_platform ?? null)} ↗
          </a>
        )}
      {pool === 'favorites' && (
        <>
          {row.collection_name && <p>{row.collection_name}</p>}
          {row.notes && <p className='lm-saved-notes'>{row.notes}</p>}
        </>
      )}
      <div className='lm-favorite-actions'>
        <SaveVehicle id={v.id} title={title} saved={saved} />
        {pool === 'favorites' && !editing && <button onClick={() => setEditing(true)}>Edit details</button>}
      </div>
      {editing && <DetailsEditor userId={userId} row={row} close={() => setEditing(false)} />}
    </article>
  );
}

function SavedPageCards({ rows, pool, userId }: { rows: SavedRow[]; pool: SavedPool; userId: string }) {
  const ids = pool === 'discoveries' ? [...new Set(rows.map((r) => r.vehicle_id))] : [];
  const saved = useSavedVehiclesOnPage(ids);
  return (
    <>
      {saved.isError && (
        <p role='alert'>
          Couldn’t read favorite status. <button onClick={() => saved.refetch()}>Retry</button>
        </p>
      )}
      {rows.map((row) => (
        <SavedCard
          key={row.id}
          pool={pool}
          row={row}
          userId={userId}
          saved={pool === 'favorites' ? true : saved.data?.includes(row.vehicle_id)}
        />
      ))}
    </>
  );
}

export default function MapFavorites() {
  const { user } = useAuth();
  const userId = user!.id; // ProtectedRoute mounts and keys this component to its signed-in viewer.
  const [params] = useSearchParams();
  const location = useLocation();
  const back = location.state?.listingMap;
  const mapHref = typeof back === 'string' && /^\/map(?:\?|$)/.test(back) ? back : '/map';
  const pool: SavedPool = params.get('pool') === 'discoveries' ? 'discoveries' : 'favorites';
  const page = useInfiniteQuery({
    queryKey: pool === 'favorites' ? [...favoriteKey(userId), 'page'] : ['saved-discoveries', userId],
    initialPageParam: null as SavedCursor | null,
    queryFn: ({ pageParam, signal }) => readSavedPage(userId, pool, pageParam, signal),
    getNextPageParam: (last) => last.next ?? undefined,
    staleTime: 0,
  });
  const rows = page.data?.pages.flatMap((p) => p.rows) ?? [];
  const count = page.data?.pages[0].count;
  return (
    <main className='lm lm-favorites' aria-label='Saved vehicles'>
      <header>
        <Link to={mapHref}>← Listing map</Link>
        <h1>Saved vehicles</h1>
      </header>
      <nav aria-label='Saved vehicle sources'>
        <Link
          to='/map?view=favorites'
          state={location.state}
          aria-current={pool === 'favorites' ? 'page' : undefined}
        >
          Favorites
        </Link>
        <Link
          to='/map?view=favorites&pool=discoveries'
          state={location.state}
          aria-current={pool === 'discoveries' ? 'page' : undefined}
        >
          Saved discoveries
        </Link>
      </nav>
      {pool === 'favorites' && rows.length > 0 && page.data && !page.isRefetchError ? (
        <FavoriteMarkets
          key={userId}
          userId={userId}
          count={count}
          pages={page.data.pages.map(part =>
            part.rows.filter(row => row.vehicle_id === row.vehicles.id).map(row => row.vehicle_id)
          )}
          hasMore={page.hasNextPage}
          fetching={page.isFetching}
          loadMore={async () => (await page.fetchNextPage()).isSuccess}
        />
      ) : count != null && (
        <h2>
          {count.toLocaleString()} {pool === 'favorites'
            ? (count === 1 ? 'favorite' : 'favorites')
            : (count === 1 ? 'saved discovery' : 'saved discoveries')}
        </h2>
      )}
      {pool === 'discoveries' && <p>Showing saved discoveries linked to public vehicle profiles.</p>}
      {page.isLoading && <p role='status'>Loading saved vehicles…</p>}
      {page.isError && (
        <p role='alert'>
          Saved vehicles could not load.{' '}
          <button onClick={() => page.isFetchNextPageError ? page.fetchNextPage() : page.refetch()}>
            Retry
          </button>
        </p>
      )}
      {page.isSuccess && rows.length === 0 && (
        <p>
          {pool === 'favorites'
            ? 'Save a vehicle on the map or in your saved discoveries to see it here.'
            : 'No saved discoveries on this account.'}
        </p>
      )}
      <div className='lm-grid'>
        {page.data?.pages.map((part, index) => (
          <SavedPageCards key={pool + index} pool={pool} rows={part.rows} userId={userId} />
        ))}
      </div>
      {page.hasNextPage && (
        <button disabled={page.isFetchingNextPage} onClick={() => page.fetchNextPage()}>
          {page.isFetchingNextPage ? 'Loading…' : 'Load more'}
        </button>
      )}
    </main>
  );
}
