// @vitest-environment node
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { GalleryUploadQueue } from './uploadQueueService';

const auth = vi.hoisted(() => ({ getUser: vi.fn(), getSession: vi.fn() }));
const upload = vi.hoisted(() => vi.fn());
vi.mock('../lib/supabase', () => ({
  supabase: { auth }, SUPABASE_URL: 'https://gallery.invalid', SUPABASE_ANON_KEY: 'fixture',
}));
vi.mock('./imageUploadService', () => ({ ImageUploadService: { uploadImage: upload } }));

const login = (id: string, anonymous = false) => ({
  user: { id, is_anonymous: anonymous }, access_token: 'fixture-' + id,
});
const queue = (owner = 'a', car = 'car') => new GalleryUploadQueue(owner, car, login(owner).access_token);
const photo = (text: string) => new File([text], 'same.png', { type: 'image/png', lastModified: 1 });
type GalleryRecord = { id: string; ownerId: string; vehicleId: string; file: File };
let current: ReturnType<typeof login> | null;
let saved: GalleryRecord[];
let abortWrite: boolean;

// Only the compound gallery index and exact composite keys are available.
// A transaction publishes all mutations at commit, or none on abort.
function transaction(name: string, mode: string) {
  expect(name).toBe('files');
  const pending = [...saved];
  const scoped = ([owner, car]: string[]) => pending.filter(f => f.ownerId === owner && f.vehicleId === car);
  let aborted = false;
  const tx = {
    error: new Error('transaction aborted'),
    abort() { aborted = true; },
    onabort: () => {}, oncomplete: () => {},
    objectStore: () => ({
      index: (key: string) => {
        expect(key).toBe('gallery');
        return {
          count: (ids: string[]) => ({ result: scoped(ids).length }),
          getAll: (ids: string[]) => ({ result: scoped(ids) }),
        };
      },
      add: (record: GalleryRecord) => pending.push(record),
      delete: ([owner, car, id]: string[]) => {
        const index = pending.findIndex(r => r.ownerId === owner && r.vehicleId === car && r.id === id);
        expect(index).toBeGreaterThanOrEqual(0);
        pending.splice(index, 1);
        return { result: undefined };
      },
    }),
  };
  queueMicrotask(() => {
    if (aborted || (abortWrite && mode === 'readwrite')) return tx.onabort();
    if (mode === 'readwrite') saved = pending;
    tx.oncomplete();
  });
  return tx;
}

const open = vi.fn((name: string) => {
  expect(name).toBe('nuke_gallery_uploads');
  const req = { result: { transaction, close() {} }, onsuccess: () => {} };
  queueMicrotask(() => req.onsuccess());
  return req;
});

beforeEach(() => {
  saved = [];
  abortWrite = false;
  current = login('a');
  vi.stubGlobal('indexedDB', { open });
  auth.getSession.mockImplementation(async () => ({ data: { session: current } }));
  auth.getUser.mockImplementation(async (token: string) => ({
    data: { user: token === current?.access_token ? current.user : null },
  }));
  upload.mockResolvedValue({ success: true, outcome: 'landed', imageId: 'landed' });
});
afterEach(() => { vi.unstubAllGlobals(); vi.resetAllMocks(); });

describe('vehicle gallery queue', () => {
  it('preserves distinct same-metadata originals across reload and scopes retry to the uploader and vehicle', async () => {
    const first = queue();
    await first.addFiles([photo('red'), photo('sky')]);
    first.close();
    expect(new Set(saved.map(f => f.id)).size).toBe(2);
    expect(await queue('a', 'other-car').pendingCount()).toBe(0);
    current = login('b');
    const other = queue('b');
    expect(await other.pendingCount()).toBe(0);
    await other.resume(vi.fn());
    expect(upload).not.toHaveBeenCalled();
    await other.addFiles([photo('sky')]);
    await other.resume(vi.fn());
    expect(upload).toHaveBeenCalledWith('car', expect.any(File), 'general', expect.objectContaining({ ownerId: 'b' }));
    expect(await Promise.all(saved.map(r => r.file.text()))).toEqual(['red', 'sky']);
    current = login('a');
    const reopened = queue();
    expect(await reopened.pendingCount()).toBe(2);
    await reopened.resume(vi.fn());
    expect(upload.mock.calls.slice(1).map(call => call[3].ownerId)).toEqual(['a', 'a']);
    expect(saved).toEqual([]);
  });

  it('refuses a stale, unverified, provisional or absent session before accessing storage', async () => {
    auth.getUser.mockResolvedValueOnce({ data: { user: login('b').user } });
    await expect(queue().pendingCount()).rejects.toThrow();
    for (current of [login('a', true), null, login('b')]) {
      await expect(queue().addFiles([photo('a')])).rejects.toThrow();
      await expect(queue().resume(vi.fn())).rejects.toThrow();
    }
    expect(open).not.toHaveBeenCalled();
    expect(upload).not.toHaveBeenCalled();
  });

  it('cannot attach a stale file selection to a login that wins during verification', async () => {
    auth.getUser.mockImplementationOnce(async () => {
      current = login('b');
      return { data: { user: login('a').user } };
    });
    await expect(queue().addFiles([photo('a')])).rejects.toThrow();
    expect(open).not.toHaveBeenCalled();
  });

  it('keeps interrupted work pending and rejects late success before cleanup or a second transfer', async () => {
    const a = queue();
    await a.addFiles([photo('one'), photo('two')]);
    upload.mockImplementationOnce(async () => {
      current = login('b');
      a.close();
      return { success: true, outcome: 'landed', imageId: 'late' };
    });
    const progress = vi.fn();
    await expect(a.resume(progress)).rejects.toThrow();
    expect(progress.mock.calls).toEqual([[0, 2, 0]]);
    expect(upload).toHaveBeenCalledOnce();
    expect(upload.mock.calls[0][3].signal.aborted).toBe(true);
    expect(await queue('b').pendingCount()).toBe(0);
    current = login('a');
    expect(await queue().pendingCount()).toBe(2);
  });

  it('rechecks the login before retiring a file when another tab switches before the auth event', async () => {
    const a = queue();
    await a.addFiles([photo('one')]);
    upload.mockImplementationOnce(async () => {
      current = login('b');
      return { success: true, outcome: 'landed', imageId: 'late' };
    });
    await expect(a.resume(vi.fn())).rejects.toThrow('Gallery login changed');
    expect(saved).toHaveLength(1);
    expect(saved[0].ownerId).toBe('a');
  });

  it('retains refusals and missing receipts but settles an exact duplicate without another insert', async () => {
    const a = queue();
    await a.addFiles([photo('one'), photo('two'), photo('three')]);
    upload.mockResolvedValueOnce({ success: false, outcome: 'refused', error: 'refused' })
      .mockResolvedValueOnce({ success: true, outcome: 'landed' })
      .mockResolvedValueOnce({ success: true, outcome: 'duplicate' });
    const result = await a.resume(vi.fn());
    expect(result.imageIds).toEqual([]);
    expect(result.duplicates).toBe(1);
    expect(result.errors).toHaveLength(2);
    expect(await Promise.all(saved.map(f => f.file.text()))).toEqual(['one', 'two']);
    await queue().resume(vi.fn());
    expect(saved).toEqual([]);
  });

  it('acknowledges neither a failed save nor a failed removal', async () => {
    const a = queue();
    abortWrite = true;
    await expect(a.addFiles([photo('one'), photo('two')])).rejects.toThrow();
    expect(saved).toEqual([]);
    abortWrite = false;
    await a.addFiles([photo('one')]);
    abortWrite = true;
    await expect(a.resume(vi.fn())).rejects.toThrow();
    expect(await queue().pendingCount()).toBe(1);
  });
});
