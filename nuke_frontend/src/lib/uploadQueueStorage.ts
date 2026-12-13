// The original nuke_global_uploads/queue has no owner witness. Leave it intact for
// explicit recovery. Older tabs must never discover new uploads in that store either.
export const UPLOAD_STORE = 'queue';

export function openUploadDb(): Promise<IDBDatabase | null> {
  return new Promise(resolve => {
    try {
      if (typeof indexedDB === 'undefined') { resolve(null); return; }
      const req = indexedDB.open('nuke_owned_uploads', 1);
      req.onupgradeneeded = () => {
        const store = req.result.createObjectStore(UPLOAD_STORE, { keyPath: ['ownerId', 'id'] });
        store.createIndex('owner', 'ownerId');
      };
      req.onsuccess = () => resolve(req.result);
      req.onerror = () => resolve(null);
    } catch { resolve(null); }
  });
}
