import { supabase } from '../lib/supabase';
import { ImageUploadService } from './imageUploadService';
import { verifiedUploadAccount, type UploadAccount } from './uploadAccount';

interface SavedFile {
  ownerId: string;
  vehicleId: string;
  id: string;
  file: File;
}

// The old nuke_upload_queue/files has no uploader. Do not open it, infer
// ownership from the vehicle, or let an old tab resume newly saved files.
function openGalleryDb(): Promise<IDBDatabase> {
  return new Promise((resolve, reject) => {
    const open = indexedDB.open('nuke_gallery_uploads', 1);
    open.onupgradeneeded = () => {
      const files = open.result.createObjectStore('files', { keyPath: ['ownerId', 'vehicleId', 'id'] });
      files.createIndex('gallery', ['ownerId', 'vehicleId']);
    };
    open.onsuccess = () => resolve(open.result);
    open.onerror = () => reject(open.error);
  });
}

/** One mounted vehicle and login. Only an acknowledged file leaves this queue.
 * A reload during transfer is equivalent to an interrupted, resumable attempt. */
export class GalleryUploadQueue {
  private readonly controller = new AbortController();
  readonly signal = this.controller.signal;
  private verification?: Promise<UploadAccount | null>;

  readonly ownerId: string;
  readonly vehicleId: string;
  private token: string;

  constructor(ownerId: string, vehicleId: string, token: string) {
    this.ownerId = ownerId;
    this.vehicleId = vehicleId;
    this.token = token;
  }

  close() {
    this.controller.abort();
    this.token = '';
    this.verification = undefined;
  }

  private async account(): Promise<UploadAccount> {
    this.signal.throwIfAborted();
    const { data: { session }, error } = await supabase.auth.getSession();
    this.signal.throwIfAborted();
    if (error || !this.token || !this.ownerId || !this.vehicleId || session?.user?.is_anonymous ||
        session?.user?.id !== this.ownerId || session.access_token !== this.token) {
      throw new Error('Gallery login changed');
    }
    // A verified, still-current token can stage offline. Retry a failed check
    // after reconnecting, never trust the cached user object on its own.
    const check = this.verification ??= verifiedUploadAccount(this.ownerId, this.token, this.signal);
    const account = await check.catch(() => null);
    this.signal.throwIfAborted();
    if (!account) {
      if (this.verification === check) this.verification = undefined;
      throw new Error('Gallery login unverified');
    }
    return account;
  }

  private async transaction<T>(mode: IDBTransactionMode, run: (store: IDBObjectStore) => IDBRequest<T> | undefined): Promise<T> {
    const db = await openGalleryDb();
    try {
      this.signal.throwIfAborted();
      return await new Promise<T>((resolve, reject) => {
        const tx = db.transaction('files', mode);
        tx.onabort = () => reject(tx.error);
        try {
          // All requests must be submitted synchronously before IndexedDB can
          // auto-commit. A failed add rolls back the whole selection.
          const request = run(tx.objectStore('files'));
          tx.oncomplete = () => resolve(request?.result as T);
        } catch (error) {
          tx.abort();
          reject(error);
        }
      });
    } finally {
      db.close();
    }
  }

  async pendingCount(): Promise<number> {
    await this.account();
    const count = await this.transaction('readonly', store => store.index('gallery').count([this.ownerId, this.vehicleId]));
    this.signal.throwIfAborted();
    return count;
  }

  async addFiles(files: File[]): Promise<void> {
    await this.account();
    await this.transaction<void>('readwrite', store => {
      // The upload service checks exact bytes. Metadata can collide.
      for (const file of files) {
        store.add({ ownerId: this.ownerId, vehicleId: this.vehicleId, id: crypto.randomUUID(), file } satisfies SavedFile);
      }
      return undefined;
    });
    this.signal.throwIfAborted();
  }

  async resume(progress: (completed: number, total: number, failed: number) => void) {
    await this.account();
    const files: SavedFile[] = await this.transaction('readonly', store =>
      store.index('gallery').getAll([this.ownerId, this.vehicleId]));
    this.signal.throwIfAborted();
    const imageIds: string[] = [];
    const errors: string[] = [];
    const notes: string[] = [];
    let duplicates = 0;
    if (files.length) progress(0, files.length, 0);
    for (const [i, record] of files.entries()) {
      if (record.ownerId !== this.ownerId || record.vehicleId !== this.vehicleId || !(record.file instanceof File)) {
        throw new Error('Saved gallery file unavailable');
      }
      const account = await this.account();
      this.signal.throwIfAborted();
      const result = await ImageUploadService.uploadImage(this.vehicleId, record.file, 'general', account);
      // Session storage can change in another tab before its auth event arrives.
      // Do not settle or publish a result to a different login in that gap.
      await this.account();
      if (result.success && (result.outcome === 'duplicate' || (result.outcome === 'landed' && result.imageId))) {
        await this.transaction('readwrite', store => store.delete([this.ownerId, this.vehicleId, record.id]));
        this.signal.throwIfAborted();
        if (result.outcome === 'duplicate') duplicates++;
        else if (result.imageId) imageIds.push(result.imageId);
        if (result.message) notes.push(result.message);
      } else {
        errors.push(result.error || 'Delivery was not confirmed');
      }
      progress(i + 1, files.length, errors.length);
    }
    return { imageIds, errors, notes, duplicates };
  }
}
