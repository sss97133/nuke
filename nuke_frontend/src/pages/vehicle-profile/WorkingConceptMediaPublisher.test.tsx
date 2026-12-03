// @vitest-environment jsdom
import { File as BrowserFile } from 'node:buffer';
import { createHash, webcrypto } from 'node:crypto';
import { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import WorkingConceptMediaPublisher from './WorkingConceptMediaPublisher';

const { getUser, from, upload, download, rpc } = vi.hoisted(() => ({
  getUser: vi.fn(), from: vi.fn(), upload: vi.fn(), download: vi.fn(), rpc: vi.fn(),
}));
vi.mock('../../lib/supabase', () => ({ supabase: { auth: { getUser }, storage: { from }, rpc } }));
const props = { vehicleId: 'car', revisionId: 'revision', accountId: 'author', onPublished: vi.fn() };
const bytes = Uint8Array.of(137, 80, 78, 71, 13, 10, 26, 10, 1);
const png = () => new File([bytes], 'exterior.png', { type: 'image/png' });
const digest = createHash('sha256').update(bytes).digest('hex');
let root: Root, host: HTMLDivElement;
const revoke = vi.fn();

beforeEach(() => {
  vi.resetAllMocks();
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true);
  vi.stubGlobal('File', BrowserFile);
  vi.stubGlobal('crypto', webcrypto);
  Object.defineProperties(URL, {
    createObjectURL: { configurable: true, value: () => 'blob:local-preview' },
    revokeObjectURL: { configurable: true, value: revoke },
  });
  host = document.createElement('div');
  document.body.append(host);
  root = createRoot(host);
  getUser.mockResolvedValue({ data: { user: { id: props.accountId } } });
  from.mockReturnValue({ upload, download });
  upload.mockResolvedValue({ error: null });
  rpc.mockResolvedValue({ data: true });
});

afterEach(async () => {
  await act(async () => root.unmount());
  host.remove();
  Reflect.deleteProperty(URL, 'createObjectURL');
  Reflect.deleteProperty(URL, 'revokeObjectURL');
  vi.unstubAllGlobals();
});

async function render(overrides: Partial<typeof props> = {}) {
  await act(async () => root.render(<WorkingConceptMediaPublisher {...props} {...overrides} />));
}
async function choose(file: File) {
  const input = host.querySelector('input')!;
  Object.defineProperty(input, 'files', { configurable: true, value: [file] });
  await act(async () => { input.dispatchEvent(new Event('change', { bubbles: true })); });
}
async function changeRole(role: string) {
  const select = host.querySelector('select')!;
  await act(async () => { select.value = role; select.dispatchEvent(new Event('change', { bubbles: true })); });
}
async function publish() {
  await act(async () => { host.querySelector<HTMLButtonElement>('[type=submit]')!.click(); });
}
async function waitFor(check: () => void) {
  await act(async () => { await vi.waitFor(check); });
}

describe('Working concept media publication', () => {
  it('previews locally, then publishes the confirmed file and digest for this author and revision', async () => {
    await render();
    await choose(png());
    expect(host.querySelector('img')?.getAttribute('src')).toBe('blob:local-preview');
    expect(host.textContent).toContain('available to everyone');
    expect(getUser).not.toHaveBeenCalled();
    expect(upload).not.toHaveBeenCalled();
    await publish();
    await waitFor(() => expect(props.onPublished).toHaveBeenCalledOnce());
    expect(from).toHaveBeenCalledWith('user-documents');
    expect(upload).toHaveBeenCalledWith('author/working-concepts/car/revision/exterior.png', expect.any(File),
      { contentType: 'image/png', cacheControl: '0', upsert: false });
    expect(rpc).toHaveBeenCalledWith('publish_vehicle_working_concept_media', {
      p_vehicle_id: 'car', p_revision_id: 'revision', p_role: 'exterior', p_sha256: digest,
    });
    expect(host.textContent).toContain('Exterior illustration published.');
    expect(revoke).toHaveBeenCalledWith('blob:local-preview');
  });

  it('recovers a partial upload only after privately comparing the bytes', async () => {
    await render();
    await changeRole('diagram');
    await choose(png());
    rpc.mockResolvedValueOnce({ data: null, error: { code: '503' } });
    await publish();
    await waitFor(() => expect(rpc).toHaveBeenCalledTimes(1));
    expect(host.textContent).toContain('retry the same file');
    upload.mockResolvedValueOnce({ error: { statusCode: '400', message: 'The resource already exists' } });
    download.mockResolvedValueOnce({ data: png() });
    await publish();
    await waitFor(() => expect(props.onPublished).toHaveBeenCalledOnce());
    expect(download).toHaveBeenCalledWith('author/working-concepts/car/revision/diagram.png');
    expect(rpc.mock.calls[1][1]).toEqual({ p_vehicle_id: 'car', p_revision_id: 'revision', p_role: 'diagram', p_sha256: digest });
  });

  it('refuses a different immutable upload even when the files have the same length', async () => {
    await render();
    await choose(png());
    const other = new Uint8Array(bytes); other[other.length - 1] = 2;
    upload.mockResolvedValue({ error: { statusCode: '409', message: 'Conflict' } });
    download.mockResolvedValue({ data: new File([other], 'existing.png') });
    await publish();
    await waitFor(() => expect(download).toHaveBeenCalledOnce());
    await vi.waitFor(() => expect(host.textContent).toContain('A different file already occupies'));
    expect(upload).toHaveBeenCalledTimes(1);
    expect(rpc).not.toHaveBeenCalled();
    expect(props.onPublished).not.toHaveBeenCalled();
  });

  it('checks the file signature, supports a local PDF preview and cancellation', async () => {
    await render();
    await choose(new File(['not an image'], 'forged.png', { type: 'image/png' }));
    expect(host.textContent).toContain('Choose a PNG file');
    expect(host.querySelector('[type=submit]')).toBeNull();
    await changeRole('booklet');
    await choose(new File(['%PDF-1.7\n'], 'concept.pdf', { type: 'application/pdf' }));
    expect(host.querySelector('a')?.getAttribute('href')).toBe('blob:local-preview');
    await act(async () => { host.querySelector<HTMLButtonElement>('[type=button]')!.click(); });
    expect(revoke).toHaveBeenCalledOnce();
    expect(upload).not.toHaveBeenCalled();
    await choose(new File(['%PDF-1.7\n'], 'concept.pdf', { type: 'application/pdf' }));
    await publish();
    await waitFor(() => expect(props.onPublished).toHaveBeenCalledOnce());
    expect(upload).toHaveBeenCalledWith('author/working-concepts/car/revision/booklet.pdf', expect.any(File),
      { contentType: 'application/pdf', cacheControl: '0', upsert: false });
  });

  it('refuses a changed account, and cancels a pending publish after navigation', async () => {
    await render();
    await choose(png());
    getUser.mockResolvedValueOnce({ data: { user: { id: 'other-author' } } });
    await publish();
    await waitFor(() => expect(getUser).toHaveBeenCalledOnce());
    expect(host.textContent).toContain('Your account changed');
    expect(upload).not.toHaveBeenCalled();

    let uploaded!: (result: { error: null }) => void;
    upload.mockImplementationOnce(() => new Promise(resolve => { uploaded = resolve; }));
    await publish();
    await waitFor(() => expect(upload).toHaveBeenCalledTimes(1));
    await render({ revisionId: 'new-revision' });
    await act(async () => uploaded({ error: null }));
    expect(rpc).not.toHaveBeenCalled();
    expect(props.onPublished).not.toHaveBeenCalled();
    expect(host.querySelector('img')).toBeNull();
  });

  it('withholds success when the stored revision is no longer eligible', async () => {
    await render();
    await choose(png());
    rpc.mockResolvedValue({ data: null, error: { code: '42501' } });
    await publish();
    await waitFor(() => expect(rpc).toHaveBeenCalledOnce());
    expect(host.textContent).toContain('own current published revision');
    expect(props.onPublished).not.toHaveBeenCalled();
    await render({ accountId: '' });
    expect(host.textContent).toBe('');
  });
});
