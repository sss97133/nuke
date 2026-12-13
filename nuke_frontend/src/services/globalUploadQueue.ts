/**
 * Global Upload Queue Manager
 *
 * CONSOLIDATED: Now uses ImageUploadService for consistent upload handling.
 * Handles background uploads across multiple vehicle profiles.
 * Persists upload state across navigation and crashes.
 * Prevents duplicate uploads using file fingerprints.
 *
 * DURABILITY: queue items (including File blobs — they are structured-cloneable)
 * are persisted to IndexedDB at enqueue time and restored on next app launch,
 * so uploads survive tab close, crashes, and offline periods. localStorage
 * (which could not hold File objects, so "recovered" items were unresumable)
 * is no longer used.
 */

import toast from 'react-hot-toast';
import { ImageUploadService } from './imageUploadService';
import { supabase } from '../lib/supabase';
import { openUploadDb, UPLOAD_STORE } from '../lib/uploadQueueStorage';
import { verifiedUploadAccount, type UploadAccount } from './uploadAccount';

/** The one line a person reads for an item that finished. */
export function uploadEndStateWords(item: { status: string; error?: string; note?: string }): string | null {
  if (item.status === 'completed') return 'Landed';
  if (item.status === 'duplicate') return item.note || 'Already uploaded; left where it is';
  if (item.status === 'failed') return `Refused: ${item.error || 'no reason given'}`;
  return null;
}

/** What a tab close does to the queue: items wait in this browser's storage and resume when the site reopens here. */
export const UPLOAD_TAB_CLOSE_LIMIT =
  'Waiting uploads are kept in this browser and resume when you reopen nuke.ag here with the same account. A private window or cleared site data loses them.';

export function isUploadEnded(status: string): boolean {
  return status === 'completed' || status === 'duplicate' || status === 'failed';
}

interface UploadItem {
  ownerId: string;
  id: string;
  /** null = personal library ("photo inbox") — server pipeline resolves the vehicle */
  vehicleId: string | null;
  vehicleName: string;
  file: File;
  /** Three end states: completed (the row landed), duplicate (the same bytes already have a row; nothing written or
   *  re-filed), failed (refused, with the reason in error). */
  status: 'pending' | 'uploading' | 'completed' | 'duplicate' | 'failed';
  progress: number;
  error?: string;
  /** For a duplicate: where the existing row is, in the upload service's words. */
  note?: string;
  fingerprint: string; // Unique identifier: filename + size + lastModified
  addedAt: number; // Timestamp when added to queue
  attempts: number; // Upload attempts (for retry backoff)
  memoryOnly?: boolean;
}

class GlobalUploadQueue {
  private queue: UploadItem[] = [];
  private listeners = new Set<(queue: UploadItem[]) => void>();
  private activeUploads = 0;
  private readonly maxConcurrent = 3;
  private readonly MAX_QUEUE_AGE_MS = 7 * 24 * 60 * 60 * 1000;
  private readonly MAX_ATTEMPTS = 3;
  private readonly db = openUploadDb();
  private readonly backingOff = new Set<UploadItem>();
  private uploadedFingerprints = new Set<string>();
  private fingerprintsPromise: Promise<void> | null = null;
  private account: UploadAccount | null = null;
  private candidate?: string | null;
  private controller = new AbortController();
  private checking: Promise<UploadAccount | null> | null = null;
  private verifiedToken?: string;

  constructor() {
    supabase.auth.onAuthStateChange((event, session) => {
      const id = event !== 'SIGNED_OUT' && session?.user && !session.user.is_anonymous ? session.user.id : null;
      // Invalidate synchronously. Do not await SDK calls inside the auth lock.
      if (!id || (this.candidate !== undefined && this.candidate !== id)) {
        this.detach();
      }
      this.candidate = id;
      if (id) {
        // A refresh may have overtaken a pending verification. Wait outside
        // the auth lock, then check the session that actually won.
        const pending = this.checking;
        setTimeout(async () => {
          await pending;
          if (this.candidate === id) void this.processQueue();
        }, 0);
      }
    });
    void this.processQueue();
    if (typeof window !== 'undefined') {
      (window as Window & { __nukeUploadQueue?: boolean }).__nukeUploadQueue = true;
      window.dispatchEvent(new Event('nuke:upload-queue'));
      window.addEventListener('online', () => void this.processQueue());
    }
  }

  private detach() {
    this.controller.abort();
    this.controller = new AbortController();
    this.account = null;
    this.verifiedToken = undefined;
    this.checking = null;
    this.queue = [];
    this.activeUploads = 0;
    this.backingOff.clear();
    this.uploadedFingerprints.clear();
    this.fingerprintsPromise = null;
    this.notifyListeners();
  }

  private authorized(): Promise<UploadAccount | null> {
    if (this.checking) return this.checking;
    const signal = this.controller.signal;
    const check = this.verify(signal).catch(() => {
      if (!signal.aborted) this.detach();
      return null;
    });
    this.checking = check;
    void check.then(() => { if (this.checking === check) this.checking = null; });
    return check;
  }

  private async verify(signal: AbortSignal): Promise<UploadAccount | null> {
    const { data: { session }, error } = await supabase.auth.getSession();
    if (signal.aborted) return null;
    if (error || !session?.access_token || !session.user?.id || session.user.is_anonymous) {
      this.detach();
      return null;
    }
    const id = session.user.id;
    if (this.candidate !== undefined && this.candidate !== id) {
      // A stale session read must never undo a newer sign-out or account event.
      this.detach();
      return null;
    }
    this.candidate = id;
    // The same verified, still-current token can stage files offline. Never
    // assign a saved file from a cached user object or the next sign-in.
    if (this.account && this.verifiedToken === session.access_token) return this.account;
    const account = await verifiedUploadAccount(id, session.access_token, signal);
    if (signal.aborted) return null;
    if (!account) { this.detach(); return null; }
    const first = !this.account;
    this.account = account;
    this.verifiedToken = session.access_token;
    if (first) await this.restoreQueue(account);
    return signal.aborted ? null : account;
  }

  private async persist(items: UploadItem[]): Promise<boolean> {
    const records = items.map(item => ({ ...item }));
    const db = await this.db;
    if (!db) return false;
    return new Promise(resolve => {
      let tx: IDBTransaction | undefined;
      try {
        tx = db.transaction([UPLOAD_STORE], 'readwrite');
        tx.oncomplete = () => resolve(true);
        tx.onabort = () => resolve(false);
        const store = tx.objectStore(UPLOAD_STORE);
        for (const record of records) store.put(record);
      } catch {
        tx?.abort();
        resolve(false);
      }
    });
  }

  private async unpersistItem(item: UploadItem) {
    const db = await this.db;
    if (!db) return;
    try {
      db.transaction([UPLOAD_STORE], 'readwrite').objectStore(UPLOAD_STORE).delete([item.ownerId, item.id]);
    } catch { /* a retry still has the same owner */ }
  }

  private async restoreQueue(account: UploadAccount) {
    const db = await this.db;
    if (!db || account.signal.aborted) return;
    try {
      const records = await new Promise<UploadItem[]>((resolve, reject) => {
        const tx = db.transaction([UPLOAD_STORE], 'readonly');
        const req = tx.objectStore(UPLOAD_STORE).index('owner').getAll(account.ownerId);
        req.onsuccess = () => resolve(req.result);
        req.onerror = () => reject(req.error);
      });
      if (account.signal.aborted) return;
      for (const rec of records) {
        if (rec.ownerId !== account.ownerId || !(rec.file instanceof Blob)) continue;
        if (Date.now() - rec.addedAt > this.MAX_QUEUE_AGE_MS || rec.status === 'completed' || rec.status === 'duplicate') {
          void this.unpersistItem(rec);
          continue;
        }
        // Interrupted transfers are pending. A settled refusal needs an explicit retry.
        const failed = rec.status === 'failed' || rec.attempts >= this.MAX_ATTEMPTS;
        this.queue.push({ ...rec, status: failed ? 'failed' : 'pending', progress: 0,
          error: failed ? rec.error || 'Upload failed' : undefined });
      }
      this.notifyListeners();
    } catch {
      if (!account.signal.aborted) console.warn('Upload queue: saved uploads could not be opened');
    }
  }

  private async loadUploadedFingerprints(account: UploadAccount) {
    try {
      const since = new Date(Date.now() - 30 * 86400_000);
      const { data } = await account.client.from('vehicle_images')
        .select('filename, file_size, taken_at')
        .eq('user_id', account.ownerId).gte('created_at', since.toISOString());
      if (account.signal.aborted) return;
      for (const img of data ?? []) {
        if (img.filename && img.file_size) {
          const taken = img.taken_at ? new Date(img.taken_at).getTime() : 0;
          this.uploadedFingerprints.add([img.filename, img.file_size, taken].join('_'));
        }
      }
    } catch { /* optional duplicate hint */ }
  }

  // The initiating form supplies its own account. A later login cannot adopt
  // an earlier file selection while the form is processing EXIF or creating a car.
  async addFiles(vehicleId: string | null, vehicleName: string, files: File[], expectedOwner: string): Promise<boolean> {
    if (!expectedOwner || !files.length) return false;
    const account = await this.authorized();
    if (!account || account.signal.aborted || account.ownerId !== expectedOwner) {
      toast.error('Files not queued. Reconnect and confirm the account that selected them.');
      return false;
    }
    if (typeof navigator === 'undefined' || navigator.onLine !== false) {
      this.fingerprintsPromise ??= this.loadUploadedFingerprints(account);
    }
    const batch: UploadItem[] = [];
    let duplicates = 0;
    for (const file of files) {
      const fingerprint = [file.name, file.size, file.lastModified].join('_');
      if (this.uploadedFingerprints.has(fingerprint)) { duplicates++; continue; }
      if (this.queue.some(item => item.fingerprint === fingerprint && item.vehicleId === vehicleId)) continue;
      const item: UploadItem = {
        id: crypto.randomUUID(), ownerId: account.ownerId, vehicleId, vehicleName, file,
        status: 'pending', progress: 0, fingerprint, addedAt: Date.now(), attempts: 0,
      };
      batch.push(item);
    }
    if (batch.length) {
      const saved = await this.persist(batch);
      if (account.signal.aborted) return false;
      if (!saved && typeof navigator !== 'undefined' && navigator.onLine === false) {
        toast.error('Browser storage unavailable. Files were not queued. Keep the originals and try again.');
        return false;
      }
      if (!saved) {
        // Keep the existing online path when the browser denies storage.
        for (const item of batch) item.memoryOnly = true;
        toast.error('Browser storage unavailable. Keep this tab open and stay signed in until the uploads finish.');
      }
      this.queue.push(...batch);
    }
    if (duplicates > 0) toast('Skipped ' + duplicates + ' already uploaded image(s)', { icon: '⏭' });
    this.notifyListeners();
    void this.processQueue();
    return true;
  }

  subscribe(listener: (queue: UploadItem[]) => void) {
    this.listeners.add(listener);
    listener(this.getQueue());
    return () => { this.listeners.delete(listener); };
  }

  getQueue() { return this.queue.map(item => ({ ...item })); }
  getVehicleUploads(vehicleId: string) { return this.getQueue().filter(item => item.vehicleId === vehicleId); }
  getActiveCount() { return this.queue.filter(item => item.status === 'pending' || item.status === 'uploading').length; }

  private async processQueue() {
    const account = await this.authorized();
    if (!account || account.signal.aborted || (typeof navigator !== 'undefined' && navigator.onLine === false)) return;
    while (this.activeUploads < this.maxConcurrent && !account.signal.aborted) {
      const next = this.queue.find(item => item.status === 'pending' && item.ownerId === account.ownerId && !this.backingOff.has(item));
      if (!next) break;
      void this.processUpload(next, account);
    }
  }

  private async processUpload(item: UploadItem, account: UploadAccount) {
    this.activeUploads++;
    item.status = 'uploading';
    item.attempts++;
    item.progress = 25;
    void this.persist([item]);
    this.notifyListeners();
    try {
      const result = await ImageUploadService.uploadImage(item.vehicleId ?? undefined, item.file, 'general', account);
      if (account.signal.aborted) return;
      if (result.outcome === 'refused') {
        item.status = 'failed';
        item.error = result.error || 'Upload refused';
        void this.persist([item]);
        return;
      }
      if (!result.success) throw new Error(result.error || 'Upload failed');
      item.status = result.outcome === 'duplicate' ? 'duplicate' : 'completed';
      item.note = result.message;
      item.progress = 100;
      this.uploadedFingerprints.add(item.fingerprint);
      void this.unpersistItem(item);
      if (item.status === 'completed') {
        window.dispatchEvent(new CustomEvent('vehicle_images_updated', { detail: { vehicleId: item.vehicleId } }));
      }
    } catch (error) {
      if (account.signal.aborted) return;
      const offline = typeof navigator !== 'undefined' && navigator.onLine === false;
      item.progress = 0;
      if (offline || item.attempts < this.MAX_ATTEMPTS) {
        item.status = 'pending';
        if (!offline) {
          this.backingOff.add(item);
          setTimeout(() => {
            if (account.signal.aborted) return;
            this.backingOff.delete(item);
            void this.processQueue();
          }, 1000 * 2 ** item.attempts);
        }
      } else {
        item.status = 'failed';
        item.error = error instanceof Error ? error.message : 'Upload failed';
      }
      void this.persist([item]);
    } finally {
      if (!account.signal.aborted) {
        this.activeUploads--;
        this.notifyListeners();
        if (item.status === 'completed' || item.status === 'duplicate') {
          setTimeout(() => {
            if (account.signal.aborted) return;
            this.queue = this.queue.filter(other => other !== item);
            this.notifyListeners();
          }, 30000);
        }
        void this.processQueue();
      }
    }
  }

  async clearCompleted(expectedOwner: string) {
    const account = await this.authorized();
    if (!account || account.signal.aborted || account.ownerId !== expectedOwner) return;
    for (const item of this.queue) if (isUploadEnded(item.status)) void this.unpersistItem(item);
    this.queue = this.queue.filter(item => !isUploadEnded(item.status));
    this.notifyListeners();
  }

  async retryFailed(expectedOwner: string) {
    const account = await this.authorized();
    if (!account || account.signal.aborted || account.ownerId !== expectedOwner) return;
    for (const item of this.queue) {
      if (item.status !== 'failed') continue;
      item.status = 'pending';
      item.progress = 0;
      item.error = undefined;
      item.attempts = 0;
      void this.persist([item]);
    }
    this.notifyListeners();
    void this.processQueue();
  }

  private notifyListeners() {
    this.listeners.forEach(listener => listener(this.getQueue()));
  }
}

export const uploadQueue = new GlobalUploadQueue();
