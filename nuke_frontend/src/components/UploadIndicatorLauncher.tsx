/**
 * UploadIndicatorLauncher — mounts the global upload indicator only when there is an upload to show.
 *
 * The indicator imports the upload queue, which brings the image upload service and its EXIF parser; every route
 * paid for that before first paint. The queue persists items (with their File blobs) in IndexedDB and resumes them
 * when it is constructed, so this keeps that behavior by loading the indicator when (a) the queue's store holds
 * something for the current account, or (b) a page has loaded the queue to start an upload (the queue announces itself).
 */
import React, { useEffect, useState } from 'react';
import { openUploadDb, UPLOAD_STORE } from '../lib/uploadQueueStorage';
import { useAuth } from '../hooks/useAuth';

export const UPLOAD_QUEUE_EVENT = 'nuke:upload-queue';
const Indicator = React.lazy(() => import('./GlobalUploadIndicator'));

/** Only a loading hint. The queue verifies the account before fetching any files. */
export async function hasPersistedUploads(ownerId?: string): Promise<boolean> {
  if (!ownerId) return false;
  const db = await openUploadDb();
  if (!db) return false;
  return new Promise(resolve => {
    try {
      const count = db.transaction([UPLOAD_STORE], 'readonly').objectStore(UPLOAD_STORE).index('owner').count(ownerId);
      count.onsuccess = () => resolve(count.result > 0);
      count.onerror = () => resolve(false);
    } catch { resolve(false); }
    finally { db.close(); }
  });
}

export default function UploadIndicatorLauncher() {
  const { user } = useAuth();
  const [show, setShow] = useState(() => typeof window !== 'undefined' && Boolean((window as Window & { __nukeUploadQueue?: boolean }).__nukeUploadQueue));
  useEffect(() => {
    if (show) return;
    let cancelled = false;
    const on = () => setShow(true);
    window.addEventListener(UPLOAD_QUEUE_EVENT, on);
    void hasPersistedUploads(user?.id).then(any => { if (any && !cancelled) setShow(true); });
    return () => { cancelled = true; window.removeEventListener(UPLOAD_QUEUE_EVENT, on); };
  }, [show, user?.id]);
  return show ? <React.Suspense fallback={null}><Indicator /></React.Suspense> : null;
}
