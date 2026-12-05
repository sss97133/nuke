import { supabase } from '../lib/supabase';

export const favoriteKey = (userId: string | undefined) => ['vehicle-favorites', userId] as const;

export function setVehicleFavorites(userId: string, vehicleIds: string[], saved: boolean) {
  const prefs = supabase.from('user_vehicle_preferences');
  if (!saved) {
    return prefs.update({ is_favorite: false }).eq('user_id', userId).in('vehicle_id', vehicleIds).select(
      'vehicle_id',
    );
  }
  return prefs.upsert(vehicleIds.map((vehicle_id) => ({ user_id: userId, vehicle_id, is_favorite: true })), {
    onConflict: 'user_id,vehicle_id',
  }).select('vehicle_id');
}

export async function readFavoriteIds(userId: string, ids: string[], signal: AbortSignal) {
  const { data, error } = await supabase.from('user_vehicle_preferences').select('vehicle_id')
    .eq('user_id', userId).eq('is_favorite', true).in('vehicle_id', ids).abortSignal(signal);
  if (error) throw error;
  return (data ?? []).map((row: { vehicle_id: string }) => row.vehicle_id);
}

export type SavedPool = 'favorites' | 'discoveries';
export type SavedVehicle = {
  id: string;
  year: number | null;
  make: string | null;
  model: string | null;
  primary_image_url: string | null;
  city: string | null;
  state: string | null;
};
export type SavedRow = {
  id: string;
  vehicle_id: string;
  vehicles: SavedVehicle;
  updated_at?: string | null;
  discovered_at?: string | null;
  notes?: string | null;
  collection_name?: string | null;
  source_url?: string | null;
  source_platform?: string | null;
};
export type SavedCursor = { id: string; clock: string | null };

export async function readSavedPage(
  userId: string,
  pool: SavedPool,
  cursor: SavedCursor | null,
  signal: AbortSignal,
) {
  const favorite = pool === 'favorites';
  const clock = favorite ? 'updated_at' : 'discovered_at';
  const columns = favorite ? 'notes,collection_name,updated_at' : 'source_url,source_platform,discovered_at';
  const base = supabase.from(favorite ? 'user_vehicle_preferences' : 'user_vehicle_discoveries')
    .select('id,vehicle_id,' + columns + ',vehicles!inner(id,year,make,model,primary_image_url,city,state)', {
      count: cursor ? undefined : 'exact',
    })
    .eq('user_id', userId).eq('vehicles.is_public', true).is('vehicles.deleted_at', null).is(
      'vehicles.merged_into_vehicle_id',
      null,
    );
  let query = favorite ? base.eq('is_favorite', true) : base.eq('interaction_status', 'saved');
  if (cursor?.clock) {
    query = query.or(
      clock + '.lt.' + cursor.clock + ',and(' + clock + '.eq.' + cursor.clock + ',id.gt.' + cursor.id + '),' +
        clock + '.is.null',
    );
  } else if (cursor) {
    query = query.is(clock, null).gt('id', cursor.id);
  }
  const { data, count, error } = await query.order(clock, { ascending: false, nullsFirst: false })
    .order('id', { ascending: true }).limit(25).abortSignal(signal);
  if (error) throw error;
  const raw = (data ?? []) as unknown as SavedRow[];
  const rows = raw.slice(0, 24);
  const last = rows[rows.length - 1];
  const next: SavedCursor | null = raw.length > 24 ? { id: last.id, clock: last[clock] ?? null } : null;
  return { rows, count, next };
}

export async function editSavedVehicle(userId: string, row: SavedRow, notes: string, collection: string) {
  const values = { notes: notes.trim() || null, collection_name: collection.trim() || null };
  const changed = (['notes', 'collection_name'] as const).filter((key) => (row[key] ?? null) !== values[key]);
  if (!changed.length) return;
  const patch = Object.fromEntries(changed.map((key) => [key, values[key]]));
  const update = supabase.from('user_vehicle_preferences').update(patch).eq('user_id', userId)
    .eq('vehicle_id', row.vehicle_id).eq('is_favorite', true);
  // Compare the row version. Private notes and collection names belong only in the request body.
  const current = row.updated_at == null
    ? update.is('updated_at', null)
    : update.eq('updated_at', row.updated_at);
  const { data, error } = await current.select('vehicle_id').maybeSingle();
  if (error) throw error;
  if (!data) throw new Error('This save changed. Reopen the notes to review the latest values.');
}
