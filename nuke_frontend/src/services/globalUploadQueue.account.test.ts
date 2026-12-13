// @vitest-environment node
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { UploadAccount } from './uploadAccount';

const fixture = vi.hoisted(() => ({
  getSession: vi.fn(), getUser: vi.fn(), onAuthStateChange: vi.fn(), uploadImage: vi.fn(),
}));
vi.mock('../lib/supabase', () => ({
  SUPABASE_URL: 'https://queue.invalid', SUPABASE_ANON_KEY: 'fixture-key', supabase: { auth: fixture },
}));
vi.mock('react-hot-toast', () => ({ default: Object.assign(vi.fn(), { error: vi.fn() }) }));
vi.mock('./imageUploadService', () => ({ ImageUploadService: fixture }));

const session = (id: string, anonymous = false) => ({
  user: { id, is_anonymous: anonymous }, access_token: 'fixture-token-' + id,
});
let current: ReturnType<typeof session> | null;
const file = (bytes = 'a') => new File([bytes], 'same.jpg', { type: 'image/jpeg', lastModified: 1 });
// Red and blue 1×1 RGB PNGs. Both are 69 bytes, with the same name and modification time.
function collisionPair() {
  return [
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC',
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNgYPgPAAEDAQAIicLsAAAAAElFTkSuQmCC',
  ].map(data => new File([Uint8Array.from(atob(data), c => c.charCodeAt(0))],
    'same.png', { type: 'image/png', lastModified: 1 }));
}
const bytesOf = async (file: File) => new Uint8Array(await file.arrayBuffer());
type Stored = { ownerId: string; id: string; file: File; status: string };
const saved = new Map<string, Stored>();
const reads = vi.fn();
function deferred<T>() {
  let resolve!: (value: T) => void;
  const promise = new Promise<T>(done => { resolve = done; });
  return { promise, resolve };
}
let pauseRead: (() => Promise<void>) | undefined;
let failSave: boolean;

// Only expose the owner index and compound key. A global scan or opening the
// unowned store fails the test. The map survives a fresh module instance.
function transaction() {
  const tx = {
    oncomplete: () => {}, onabort: () => {},
    objectStore: () => ({
      index: (name: string) => ({
        getAll: (owner: string) => {
          reads(name, owner);
          const req = { result: [...saved.values()].filter(item => item.ownerId === owner), onsuccess: () => {} };
          void Promise.resolve(pauseRead?.()).then(() => req.onsuccess());
          return req;
        },
      }),
      put: (record: Stored) => {
        if (!failSave) saved.set(record.ownerId + record.id, { ...record });
        queueMicrotask(() => failSave ? tx.onabort() : tx.oncomplete());
      },
      delete: ([owner, id]: string[]) => saved.delete(owner + id),
    }),
  };
  return tx;
}

async function launch(owner: string | null) {
  vi.resetModules();
  // Reload keeps IndexedDB but discards the old document and its online handlers.
  vi.stubGlobal('window', new EventTarget());
  current = owner ? session(owner) : null;
  return (await import('./globalUploadQueue')).uploadQueue;
}

function change(owner: string | null) {
  current = owner ? session(owner) : null;
  fixture.onAuthStateChange.mock.calls.at(-1)![0](owner ? 'SIGNED_IN' : 'SIGNED_OUT', current);
}

function online() {
  vi.stubGlobal('navigator', { onLine: true });
  window.dispatchEvent(new Event('online'));
}

beforeEach(() => {
  vi.useFakeTimers();
  vi.resetAllMocks();
  saved.clear();
  failSave = false;
  pauseRead = undefined;
  vi.stubGlobal('navigator', { onLine: false });
  vi.stubGlobal('indexedDB', { open: vi.fn(() => {
    const req = { result: { transaction }, onsuccess: () => {} };
    queueMicrotask(() => req.onsuccess());
    return req;
  }) });
  vi.stubGlobal('fetch', vi.fn(async () => Response.json([])));
  fixture.getSession.mockImplementation(async () => ({ data: { session: current } }));
  fixture.getUser.mockImplementation(async () => ({ data: { user: current?.user } }));
  fixture.uploadImage.mockResolvedValue({ success: true, outcome: 'landed' });
});

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

describe('global uploads belong to the verified account at selection', () => {
  it('keeps distinct same-metadata selections for one car through offline reload', async () => {
    const queue = await launch('A');
    const pair = collisionPair();
    expect(pair.map(f => [f.name, f.size, f.lastModified])).toEqual([['same.png', 69, 1], ['same.png', 69, 1]]);
    expect(await bytesOf(pair[0])).not.toEqual(await bytesOf(pair[1]));
    for (const image of pair) expect(await queue.addFiles('car', 'Car', [image], 'A')).toBe(true);
    expect(saved.size).toBe(2);
    expect(new Set(queue.getQueue().map(item => item.id)).size).toBe(2);
    const restored = await launch('A');
    await vi.waitFor(() => expect(restored.getActiveCount()).toBe(2));
    online();
    await vi.waitFor(() => expect(saved.size).toBe(0));
    const transfers = fixture.uploadImage.mock.calls.map(([, image]) => image as File);
    expect(await Promise.all(transfers.map(bytesOf))).toEqual(await Promise.all(pair.map(bytesOf)));
    expect(fetch).not.toHaveBeenCalled();
  });

  it('queues a collision after delivery and leaves byte-identical duplicate decisions to the service', async () => {
    const queue = await launch('A');
    const [red, blue] = collisionPair();
    const updated = vi.fn();
    window.addEventListener('vehicle_images_updated', updated);
    online();
    for (const image of [red, blue]) {
      await queue.addFiles('car', 'Car', [image], 'A');
      await vi.waitFor(() => expect(saved.size).toBe(0));
    }
    expect(updated).toHaveBeenCalledTimes(2);
    fixture.uploadImage.mockResolvedValueOnce({ success: true, outcome: 'duplicate', message: 'Already on this vehicle' });
    await queue.addFiles('car', 'Car', [collisionPair()[0]], 'A');
    await vi.waitFor(() => expect(queue.getQueue().map(item => item.status)).toEqual(['completed', 'completed', 'duplicate']));
    expect(updated).toHaveBeenCalledTimes(2);
    expect(fixture.uploadImage).toHaveBeenCalledTimes(3);
    expect(fetch).not.toHaveBeenCalled();
  });

  it('reports the service result for each file in one selection, including an unfiled delivery and a refusal', async () => {
    const queue = await launch('A');
    const { uploadEndStateWords } = await import('./globalUploadQueue');
    fixture.uploadImage.mockResolvedValueOnce({ success: true, outcome: 'landed', message: 'Landed in your unfiled photos' })
      .mockResolvedValueOnce({ success: false, outcome: 'refused', error: 'Storage refused' });
    online();
    await queue.addFiles('car', 'Car', collisionPair(), 'A');
    await vi.waitFor(() => expect(queue.getActiveCount()).toBe(0));
    expect(queue.getQueue().map(uploadEndStateWords)).toEqual(['Landed in your unfiled photos', 'Refused: Storage refused']);
    expect(saved.size).toBe(1);
    expect(fetch).not.toHaveBeenCalled();
  });

  it('resumes only the original bytes and vehicle after offline reload, even with identical file metadata', async () => {
    const a = await launch('A');
    expect(await a.addFiles('car-A', 'A only', [file()], 'A')).toBe(true);
    expect(saved.size).toBe(1);
    expect(JSON.stringify([...saved.values()])).not.toContain('fixture-token');
    expect(indexedDB.open).toHaveBeenCalledWith('nuke_owned_uploads', 1);
    expect(indexedDB.open).toHaveBeenCalledTimes(1);

    const b = await launch('B');
    const seen = vi.fn();
    b.subscribe(seen);
    await vi.waitFor(() => expect(reads).toHaveBeenLastCalledWith('owner', 'B'));
    expect(seen.mock.calls.every(([items]) => items.length === 0)).toBe(true);
    expect(b.getVehicleUploads('car-A')).toEqual([]);
    expect(fixture.uploadImage).not.toHaveBeenCalled();
    expect(await b.addFiles('car-B', 'B only', [file('b')], 'B')).toBe(true);
    expect(saved.size).toBe(2);
    online();
    await vi.waitFor(() => expect(saved.size).toBe(1));
    change(null);
    expect(b.getQueue()).toEqual([]);
    change('A');
    await vi.waitFor(() => expect(saved.size).toBe(0));
    const transfers = await Promise.all(fixture.uploadImage.mock.calls.map(async ([car, bytes, , account]) =>
      [car, await bytes.text(), account.ownerId]));
    expect(transfers).toEqual([['car-B', 'b', 'B'], ['car-A', 'a', 'A']]);
  });

  it('rejects signed-out, anonymous, wrong token owner, stale form and failed storage without a transfer', async () => {
    const queue = await launch(null);
    const add = () => queue.addFiles(null, 'Inbox', [file()], 'A');
    expect(await add()).toBe(false);
    current = session('A', true);
    expect(await add()).toBe(false);
    change('A');
    fixture.getUser.mockResolvedValueOnce({ data: { user: session('B').user } });
    expect(await add()).toBe(false);
    expect(reads).not.toHaveBeenCalled();
    change('B');
    expect(await add()).toBe(false);
    failSave = true;
    expect(await queue.addFiles(null, 'Inbox', [file()], 'B')).toBe(false);
    expect(queue.getQueue()).toEqual([]);
    expect(saved.size).toBe(0);
    expect(fixture.uploadImage).not.toHaveBeenCalled();
  });

  it('discards verification that finishes after sign-out even if the cached session still reads A', async () => {
    const gate = deferred<unknown>();
    fixture.getUser.mockReturnValueOnce(gate.promise);
    const queue = await launch('A');
    const added = queue.addFiles(null, 'Inbox', [file()], 'A');
    await vi.waitFor(() => expect(fixture.getUser).toHaveBeenCalledWith('fixture-token-A'));
    change(null);
    current = session('A');
    gate.resolve({ data: { user: current.user } });
    expect(await added).toBe(false);
    expect(await queue.addFiles(null, 'Inbox', [file()], 'A')).toBe(false);
    expect(reads).not.toHaveBeenCalled();
    expect(saved.size).toBe(0);
  });

  it('ignores a late restore after switching accounts', async () => {
    const queue = await launch('A');
    await queue.addFiles(null, 'A only', [file()], 'A');
    change(null);
    const gate = deferred<void>();
    pauseRead = () => gate.promise;
    change('A');
    await vi.waitFor(() => expect(reads).toHaveBeenCalledTimes(2));
    change('B');
    const listener = vi.fn();
    queue.subscribe(listener);
    gate.resolve();
    await vi.advanceTimersByTimeAsync(1);
    expect(listener.mock.calls.every(([items]) => items.length === 0)).toBe(true);
    expect(saved.size).toBe(1);
  });

  it('can resume after a same-account token refresh overtakes verification', async () => {
    const original = await launch('A');
    await original.addFiles('car-A', 'A only', [file()], 'A');
    const gate = deferred<unknown>();
    fixture.getUser.mockReturnValueOnce(gate.promise);
    const restored = await launch('A');
    await vi.waitFor(() => expect(fixture.getUser).toHaveBeenCalledTimes(2));
    current = { ...session('A'), access_token: 'fixture-refreshed' };
    fixture.onAuthStateChange.mock.calls.at(-1)![0]('TOKEN_REFRESHED', current);
    await vi.advanceTimersByTimeAsync(1);
    gate.resolve({ data: { user: current.user } });
    await vi.waitFor(() => expect(restored.getQueue()).toHaveLength(1));
    expect(fixture.getUser).toHaveBeenLastCalledWith('fixture-refreshed');
    online();
    await vi.waitFor(() => expect(saved.size).toBe(0));
    expect(fixture.uploadImage).toHaveBeenCalledOnce();
  });

  it('keeps the online fallback in the verified tab when IndexedDB refuses the save', async () => {
    const queue = await launch('A');
    failSave = true;
    online();
    const gate = deferred<unknown>();
    fixture.uploadImage.mockReturnValueOnce(gate.promise);
    expect(await queue.addFiles(null, 'Inbox', [file()], 'A')).toBe(true);
    await vi.waitFor(() => expect(fixture.uploadImage).toHaveBeenCalledOnce());
    expect(queue.getQueue()[0]).toMatchObject({ ownerId: 'A', memoryOnly: true });
    change('B');
    gate.resolve({ success: true, outcome: 'landed' });
    await vi.advanceTimersByTimeAsync(1);
    expect(queue.getQueue()).toEqual([]);
    expect(fixture.uploadImage).toHaveBeenCalledOnce();
    expect(saved.size).toBe(0);
  });

  it('pins real SDK fetches, aborts stale clients and ignores late success until the owner returns', async () => {
    const queue = await launch('A');
    const gate = deferred<unknown>();
    fixture.uploadImage.mockReturnValueOnce(gate.promise);
    const updated = vi.fn();
    window.addEventListener('vehicle_images_updated', updated);
    online();
    await queue.addFiles('car', 'A only', [file()], 'A');
    await vi.waitFor(() => expect(fixture.uploadImage).toHaveBeenCalledOnce());
    const account: UploadAccount = fixture.uploadImage.mock.calls[0][3];
    current = session('B'); // SDK storage changes before the event reaches this tab
    await account.client.from('vehicle_images').select('id');
    const requests = vi.mocked(fetch).mock.calls;
    expect(requests.length).toBeGreaterThan(0);
    expect(requests.every(([, init]) => new Headers(init?.headers).get('authorization') === 'Bearer fixture-token-A')).toBe(true);
    const before = requests.length;
    change('B');
    expect(account.signal.aborted).toBe(true);
    expect(queue.getQueue()).toEqual([]);
    await account.client.from('vehicle_images').select('id');
    expect(requests).toHaveLength(before);
    gate.resolve({ success: true, outcome: 'landed' });
    await vi.advanceTimersByTimeAsync(10);
    expect(updated).not.toHaveBeenCalled();
    expect(saved.size).toBe(1);
    change('A');
    await vi.waitFor(() => expect(updated).toHaveBeenCalledOnce());
    expect(saved.size).toBe(0);
  });

  it('scopes delayed retries, refused records, manual retry and clear to the same account', async () => {
    const queue = await launch('A');
    fixture.uploadImage.mockRejectedValueOnce(new Error('interrupted'))
      .mockResolvedValueOnce({ success: false, outcome: 'refused', error: 'refused' });
    online();
    await queue.addFiles(null, 'A only', [file()], 'A');
    await vi.waitFor(() => expect(fixture.uploadImage).toHaveBeenCalledOnce());
    change('B');
    await vi.advanceTimersByTimeAsync(4000);
    expect(fixture.uploadImage).toHaveBeenCalledOnce();
    change('A');
    await vi.waitFor(() => expect(queue.getQueue()[0]?.status).toBe('failed'));
    change(null);
    change('A');
    await vi.waitFor(() => expect(queue.getQueue()[0]?.status).toBe('failed'));
    await queue.retryFailed('B');
    await queue.clearCompleted('B');
    expect(saved.size).toBe(1);
    expect(fixture.uploadImage).toHaveBeenCalledTimes(2);
    await queue.retryFailed('A');
    await vi.waitFor(() => expect(saved.size).toBe(0));
    expect(fixture.uploadImage).toHaveBeenCalledTimes(3);
  });
});
