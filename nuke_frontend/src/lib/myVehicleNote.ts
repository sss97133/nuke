/**
 * The signed-in person's own note about a car: a vehicle_notes row that row security shows to its writer only.
 * vehicles.notes is a public column (auction and advert text) and is never read or written here.
 */
import { supabase } from './supabase';

/** The label trg_shop_note gives a note typed into an older form, so the box finds that one too. */
const NOTE_BOX = 'vehicles.notes';

/** The note as last read or saved; id is null while the person has none on this car. */
export interface MyVehicleNote { id: string | null; note: string }

export async function loadMyVehicleNote(vehicleId: string, userId: string): Promise<MyVehicleNote> {
  const { data, error } = await supabase
    .from('vehicle_notes')
    .select('id, note')
    .eq('vehicle_id', vehicleId)
    .eq('user_id', userId)
    .eq('source', NOTE_BOX)
    .order('created_at', { ascending: false })
    .limit(1)
    .maybeSingle();
  if (error) {
    console.error('[vehicle_notes] load', error);
    throw new Error('Your private note could not be loaded.');
  }
  return { id: data?.id ?? null, note: data?.note ?? '' };
}

/** Saves the box. Text that did not change writes nothing; an emptied box empties the row, which stays. */
export async function saveMyVehicleNote(vehicleId: string, userId: string, last: MyVehicleNote, note: string): Promise<MyVehicleNote> {
  if (note === last.note) return last;
  const { data, error } = await (last.id
    ? supabase.from('vehicle_notes').update({ note }).eq('id', last.id)
    : supabase.from('vehicle_notes').insert({ vehicle_id: vehicleId, user_id: userId, source: NOTE_BOX, note })
  ).select('id').maybeSingle();
  if (error || !data) {
    console.error('[vehicle_notes] save', error ?? 'no row was written');
    throw new Error('Your private note was not saved, and nothing else was changed. Please try again.');
  }
  return { id: data.id, note };
}
