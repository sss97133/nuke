/**
 * /capture?car=<id>: the link a person's own assistant gives them for the photos on their phone (add_photos_page, from the
 * connector's my_garage). One car, one button. The files go to the shared upload queue, like every other photo.
 */
import { useEffect, useRef, useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';
import { uploadQueue } from '../services/globalUploadQueue';
import Link from '../components/PrefetchLink';
import './car-photos.css';

const UUID = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

export function CarPhotos({ carId, userId }: { carId: string; userId: string }) {
  const picker = useRef<HTMLInputElement>(null);
  const [mine, setMine] = useState<string[]>([]), [queue, setQueue] = useState(() => uploadQueue.getQueue()), [missed, setMissed] = useState<string[]>([]);
  useEffect(() => uploadQueue.subscribe(now => {
    setQueue(now);
    setMissed(was => { const more = now.filter(i => i.unfiled && i.vehicleId === carId && !was.includes(i.id)).map(i => i.id); return more.length ? [...was, ...more] : was; });
  }), [carId]);
  const { data: car, isPending, isError } = useQuery({
    queryKey: ['car-photos', userId, carId], enabled: UUID.test(carId),
    queryFn: async () => {
      const [may, read] = await Promise.all([
        supabase.rpc('user_can_edit_vehicle', { p_vehicle_id: carId, p_user_id: userId }),
        supabase.from('vehicles').select('year, make, model').eq('id', carId).maybeSingle(),
      ]);
      if (may.error || read.error) throw may.error ?? read.error;
      return may.data === true ? read.data : null;
    },
  });
  if (isError) return <main className="car-photos"><p>This car could not be opened. Reload the page to try again.</p></main>;
  if (UUID.test(carId) && isPending) return <main className="car-photos" aria-busy="true"><p>Loading…</p></main>;
  if (!car) return <main className="car-photos"><p>This is not one of your cars. You may be signed in to another account.</p><Link to="/garage">Open my garage</Link></main>;

  const name = [car.year, car.make, car.model].filter(Boolean).join(' ');
  const add = async (files: File[]) => {
    const before = new Set(uploadQueue.getQueue().map(i => i.id));
    if (await uploadQueue.addFiles(carId, name, files, userId)) {
      const added = uploadQueue.getQueue().filter(i => !before.has(i.id) && i.vehicleId === carId).map(i => i.id);
      setMine(ids => [...ids, ...added]);
    }
  };
  const sent = queue.filter(i => mine.includes(i.id));
  const count = (...states: string[]) => sent.filter(i => states.includes(i.status)).length;
  const going = count('pending', 'uploading'), failed = sent.filter(i => i.status === 'failed');
  // A finished upload leaves the queue after a while, so one that missed the car is remembered here.
  const there = mine.length - going - failed.length - missed.filter(id => mine.includes(id)).length;
  return (
    <main className="car-photos">
      <h1>{name}</h1>
      <button type="button" className="button button-primary" onClick={() => picker.current?.click()}>{mine.length ? 'Add more photos' : 'Choose photos'}</button>
      <input ref={picker} type="file" multiple hidden accept="image/*" aria-label={`Photos of your ${name}`}
        onChange={e => { const files = [...(e.target.files ?? [])]; e.target.value = ''; if (files.length) void add(files); }} />
      <div role="status">
        {mine.length > 0 && <p>{there} of {mine.length} on your car{going ? '. Keep this page open.' : '.'}</p>}
        {missed.length > 0 && <p>{missed.length} saved to your photos, not to this car.</p>}
        {failed.length > 0 && <p>{failed.length} not added: {failed[0].error || 'no reason given'}</p>}
      </div>
      <Link to={`/vehicle/${carId}`}>Open the car's page</Link>
    </main>
  );
}
