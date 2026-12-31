import { afterEach, describe, expect, it, vi } from 'vitest';

const createSignedUrl = vi.fn();
vi.mock('./supabase', () => ({ supabase: { storage: { from: () => ({ createSignedUrl }) } } }));

import { openPrivatePaper, privateStoragePath, signPrivateStorageUrl } from './privateStorage';

const base = 'https://qkgaybvrernstplzjaam.supabase.co/storage/v1/object';

describe('privateStoragePath', () => {
  it('finds the bucket and path of a stored public URL to a private document bucket', () => {
    expect(privateStoragePath(`${base}/public/deal-documents/documents/2026/a%20b.jpg`))
      .toEqual({ bucket: 'deal-documents', path: 'documents/2026/a b.jpg' });
    expect(privateStoragePath(`${base}/sign/user-documents/u1/title.jpg?token=x`))
      .toEqual({ bucket: 'user-documents', path: 'u1/title.jpg' });
  });
  it('leaves public buckets and other hosts alone', () => {
    expect(privateStoragePath(`${base}/public/vehicle-images/v1/1.jpg`)).toBeNull();
    expect(privateStoragePath('https://example.invalid/doc.pdf')).toBeNull();
  });
});

describe('signPrivateStorageUrl', () => {
  it('returns a signed URL for a private document and the URL unchanged otherwise', async () => {
    createSignedUrl.mockResolvedValueOnce({ data: { signedUrl: 'https://signed.invalid/1' }, error: null });
    await expect(signPrivateStorageUrl(`${base}/public/deal-documents/d/1.jpg`)).resolves.toBe('https://signed.invalid/1');
    expect(createSignedUrl).toHaveBeenCalledWith('d/1.jpg', 3600, undefined);
    await expect(signPrivateStorageUrl(`${base}/public/vehicle-images/v/1.jpg`)).resolves.toBe(`${base}/public/vehicle-images/v/1.jpg`);
  });
  it('keeps the stored URL when signing is refused', async () => {
    createSignedUrl.mockResolvedValueOnce({ data: null, error: { message: 'not allowed' } });
    await expect(signPrivateStorageUrl(`${base}/public/user-documents/u/1.jpg`)).resolves.toBe(`${base}/public/user-documents/u/1.jpg`);
  });
  it('signs transformation options on the same private object and leaves refusals private', async () => {
    const raw = `${base}/authenticated/user-documents/u/receipt.heic`;
    const transform = { width: 1800, height: 1800, resize: 'contain' as const, quality: 90 };
    createSignedUrl.mockResolvedValueOnce({ data: { signedUrl: 'https://signed.invalid/preview' }, error: null });
    await expect(signPrivateStorageUrl(raw, 60, transform)).resolves.toBe('https://signed.invalid/preview');
    expect(createSignedUrl).toHaveBeenLastCalledWith('u/receipt.heic', 60, { transform });
    createSignedUrl.mockResolvedValueOnce({ data: null, error: { message: 'not allowed' } });
    await expect(signPrivateStorageUrl(raw, 60, transform)).resolves.toBe(raw);
  });
});

describe('openPrivatePaper', () => {
  const target = { bucket: 'user-documents', path: 'u/papers/1/invoice.pdf' };
  const steps: string[] = [];
  const page = (tab: boolean) => {
    steps.length = 0;
    const here = { opener: 'us' as unknown, location: { replace: (a: string) => steps.push(`tab ${a}`) }, close: () => steps.push('closed') };
    vi.stubGlobal('window', { open: () => { steps.push('opened'); return tab ? here : null; }, location: { assign: (a: string) => steps.push(`here ${a}`) } });
    return here;
  };
  const answers = (answer: unknown) => createSignedUrl.mockImplementationOnce(async () => { steps.push('signed'); return answer; });
  afterEach(() => vi.unstubAllGlobals());

  it('opens the tab within the click and gives it the address once that is signed', async () => {
    const tab = page(true);
    answers({ data: { signedUrl: 'https://signed.invalid/1' }, error: null });
    await expect(openPrivatePaper(target)).resolves.toBe(true);
    expect(steps).toEqual(['opened', 'signed', 'tab https://signed.invalid/1']);
    expect(createSignedUrl).toHaveBeenLastCalledWith('u/papers/1/invoice.pdf', 600, undefined);
    expect(tab.opener).toBeNull();
  });
  it('closes the tab again when the store refuses this viewer', async () => {
    page(true);
    answers({ data: null, error: { message: 'not allowed' } });
    await expect(openPrivatePaper(target)).resolves.toBe(false);
    expect(steps).toEqual(['opened', 'signed', 'closed']);
  });
  it('opens in this tab where the browser allows no other', async () => {
    page(false);
    answers({ data: { signedUrl: 'https://signed.invalid/2' }, error: null });
    await expect(openPrivatePaper(target)).resolves.toBe(true);
    expect(steps).toEqual(['opened', 'signed', 'here https://signed.invalid/2']);
  });
});
